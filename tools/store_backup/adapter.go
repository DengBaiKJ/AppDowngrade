// Package main adapts the pinned ipatool public API for a single, app-owned
// Apple account. It downloads licensed original packages and never installs.
package main

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/majd/ipatool/v2/pkg/appstore"
	"github.com/majd/ipatool/v2/pkg/util/operatingsystem"
)

const maxVaultBytes = 4 * 1024 * 1024

var (
	errStorage       = errors.New("account storage unavailable")
	errMissing       = fs.ErrNotExist
	operationPattern = regexp.MustCompile(`^[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$`)
	bundlePattern    = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9._-]{0,254}$`)
	keyPattern       = regexp.MustCompile(`^[A-Za-z0-9._-]{1,80}$`)
)

type request struct {
	OperationID string `json:"operationID"`
	Action      string `json:"action"`
	Email       string `json:"email,omitempty"`
	Password    string `json:"password,omitempty"`
	AuthCode    string `json:"authCode,omitempty"`
	AppStoreID  int64  `json:"appStoreID,omitempty"`
	VersionID   int64  `json:"versionID,omitempty"`
	BundleID    string `json:"bundleID,omitempty"`
	Name        string `json:"name,omitempty"`
	OutputPath  string `json:"outputPath,omitempty"`
}

// Only these fields cross back to the UI. Never return upstream errors, URLs,
// cookies, machine state, or account tokens.
type result struct {
	OK          bool   `json:"ok"`
	Code        string `json:"code"`
	MaskedEmail string `json:"maskedEmail,omitempty"`
	Path        string `json:"path,omitempty"`
}

func failed(code string) result { return result{Code: code} }

type backing interface {
	Read() ([]byte, error)
	Write([]byte) error
}

type accountVault struct {
	Schema    int               `json:"schema"`
	MachineID string            `json:"machineID"`
	Keys      map[string][]byte `json:"keys"`
	Cookies   []savedCookie     `json:"cookies,omitempty"`
}

// The library sees only an in-memory transaction. Failed authentication and
// cancelled operations cannot overwrite a working account in Keychain.
type memoryKeys struct {
	mu     sync.Mutex
	values map[string][]byte
}

func cloneKeys(values map[string][]byte) *memoryKeys {
	m := &memoryKeys{values: make(map[string][]byte, len(values))}
	for key, value := range values {
		m.values[key] = append([]byte(nil), value...)
	}
	return m
}

func (m *memoryKeys) Get(key string) ([]byte, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	value, ok := m.values[key]
	if !ok {
		return nil, errMissing
	}
	return append([]byte(nil), value...), nil
}

func (m *memoryKeys) Set(key string, value []byte) error {
	if !keyPattern.MatchString(key) || len(value) > 2*1024*1024 {
		return errStorage
	}
	if key == "account" {
		var account appstore.Account
		if json.Unmarshal(value, &account) != nil {
			return errStorage
		}
		account.Password = ""
		var err error
		value, err = json.Marshal(account)
		if err != nil {
			return errStorage
		}
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	if _, ok := m.values[key]; !ok && len(m.values) >= 16 {
		return errStorage
	}
	m.values[key] = append([]byte(nil), value...)
	return nil
}

func (m *memoryKeys) Remove(key string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	delete(m.values, key)
	return nil
}

func (m *memoryKeys) snapshot() map[string][]byte {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make(map[string][]byte, len(m.values))
	for key, value := range m.values {
		out[key] = append([]byte(nil), value...)
	}
	return out
}

type appleClient interface {
	Login(appstore.LoginInput) (appstore.LoginOutput, error)
	AccountInfo() (appstore.AccountInfoOutput, error)
	Download(appstore.DownloadInput) (appstore.DownloadOutput, error)
	ReplicateSinf(appstore.ReplicateSinfInput) error
}

type clientFactory func(*memoryKeys, *sessionCookies, string) appleClient

// This is an installation-owned identifier, not a private hardware identifier.
// It is kept in the same local Keychain vault as the normal account session.
type installationMachine struct{ id string }

func (m installationMachine) MacAddress() (string, error) { return m.id, nil }
func (installationMachine) HomeDirectory() string         { home, _ := os.UserHomeDir(); return home }
func (installationMachine) ReadPassword(int) ([]byte, error) {
	return nil, errors.New("interactive terminal input unavailable")
}

func normalClient(keys *memoryKeys, cookies *sessionCookies, machineID string) appleClient {
	return appstore.NewAppStore(appstore.Args{Keychain: keys, CookieJar: cookies,
		OperatingSystem: operatingsystem.New(), Machine: installationMachine{id: machineID}})
}

type session struct {
	client  appleClient
	keys    *memoryKeys
	cookies *sessionCookies
	email   string
	expires time.Time
}

type operation struct {
	id     string
	ctx    context.Context
	cancel context.CancelFunc
}

type service struct {
	serial      sync.Mutex
	operationMu sync.Mutex
	active      *operation
	cancelled   map[string]time.Time
	backing     backing
	factory     clientFactory
	clock       func() time.Time
	pending     *session
}

func newService(b backing, factory clientFactory) *service {
	return &service{backing: b, factory: factory, clock: time.Now, cancelled: make(map[string]time.Time)}
}

func (s *service) cancel(id string) {
	if !operationPattern.MatchString(id) {
		return
	}
	id = strings.ToLower(id)
	s.operationMu.Lock()
	defer s.operationMu.Unlock()
	if s.active != nil && s.active.id == id {
		s.active.cancel()
		return
	}
	// Also cover cancellation while the caller's background queue has not yet
	// entered Go. Old IDs can never cancel a different request.
	now := s.clock()
	for key, at := range s.cancelled {
		if now.Sub(at) > 10*time.Minute {
			delete(s.cancelled, key)
		}
	}
	if len(s.cancelled) >= 128 {
		oldest := ""
		var at time.Time
		for key, value := range s.cancelled {
			if oldest == "" || value.Before(at) {
				oldest, at = key, value
			}
		}
		delete(s.cancelled, oldest)
	}
	s.cancelled[id] = now
}

func (s *service) begin(id string) *operation {
	s.operationMu.Lock()
	defer s.operationMu.Unlock()
	ctx, cancel := context.WithCancel(context.Background())
	op := &operation{id: strings.ToLower(id), ctx: ctx, cancel: cancel}
	if _, exists := s.cancelled[op.id]; exists {
		delete(s.cancelled, op.id)
		cancel()
	}
	s.active = op
	return op
}

func (s *service) finish(op *operation) {
	s.operationMu.Lock()
	defer s.operationMu.Unlock()
	op.cancel()
	if s.active == op {
		s.active = nil
	}
	delete(s.cancelled, op.id)
}

func (s *service) handle(r request) (out result) {
	if !operationPattern.MatchString(r.OperationID) {
		return failed("invalid_request")
	}
	if !s.serial.TryLock() {
		return failed("busy")
	}
	defer s.serial.Unlock()
	op := s.begin(r.OperationID)
	defer s.finish(op)
	defer func() {
		if recover() != nil {
			s.pending = nil
			out = failed("storage")
		}
	}()
	if op.ctx.Err() != nil {
		return failed("cancelled")
	}
	if !map[string]bool{"status": true, "login": true, "logout": true, "download": true}[r.Action] {
		return failed("invalid_request")
	}
	vault, err := s.load()
	if err != nil {
		return failed("storage")
	}
	if s.pending != nil && !s.clock().Before(s.pending.expires) {
		s.pending = nil
	}
	switch r.Action {
	case "status":
		account, valid := vaultAccount(vault)
		if !valid {
			return result{OK: true, Code: "no_account"}
		}
		return result{OK: true, Code: "ok", MaskedEmail: mask(account.Email)}
	case "logout":
		s.pending = nil
		vault.Keys = make(map[string][]byte)
		vault.Cookies = nil
		if op.ctx.Err() != nil {
			return failed("cancelled")
		}
		if s.persist(vault) != nil {
			return failed("storage")
		}
		return result{OK: true, Code: "ok"}
	case "login":
		return s.login(r, op, vault)
	case "download":
		return s.download(r, op, vault)
	}
	return failed("invalid_request")
}

func (s *service) load() (accountVault, error) {
	data, err := s.backing.Read()
	if errors.Is(err, errMissing) {
		var id [6]byte
		if _, err = rand.Read(id[:]); err != nil {
			return accountVault{}, errStorage
		}
		id[0] = (id[0] | 2) & 0xfe
		parts := make([]string, len(id))
		for i, b := range id {
			parts[i] = hex.EncodeToString([]byte{b})
		}
		vault := accountVault{Schema: 1, MachineID: strings.Join(parts, ":"), Keys: make(map[string][]byte)}
		return vault, s.persist(vault)
	}
	var vault accountVault
	if err != nil || len(data) > maxVaultBytes || json.Unmarshal(data, &vault) != nil || vault.Schema != 1 ||
		!regexp.MustCompile(`^(?:[0-9a-f]{2}:){5}[0-9a-f]{2}$`).MatchString(vault.MachineID) || len(vault.Keys) > 16 {
		return accountVault{}, errStorage
	}
	if vault.Keys == nil {
		vault.Keys = make(map[string][]byte)
	}
	keys := cloneKeys(nil)
	for key, value := range vault.Keys {
		if keys.Set(key, value) != nil {
			return accountVault{}, errStorage
		}
	}
	vault.Keys = keys.snapshot()
	if _, err = newSessionCookies(vault.Cookies); err != nil {
		return accountVault{}, errStorage
	}
	return vault, nil
}

func (s *service) persist(vault accountVault) error {
	data, err := json.Marshal(vault)
	if err != nil || len(data) > maxVaultBytes {
		return errStorage
	}
	return s.backing.Write(data)
}

func vaultAccount(vault accountVault) (appstore.Account, bool) {
	var account appstore.Account
	err := json.Unmarshal(vault.Keys["account"], &account)
	account.Password = ""
	return account, err == nil && account.Email != "" && account.PasswordToken != "" && account.DirectoryServicesID != ""
}

func mask(email string) string {
	name, domain, ok := strings.Cut(email, "@")
	if !ok || name == "" || domain == "" {
		return "已登录"
	}
	return string([]rune(name)[:1]) + "••••@" + domain
}

func (s *service) candidate(vault accountVault, login bool) (*session, error) {
	keys := cloneKeys(vault.Keys)
	entries := vault.Cookies
	if login {
		_ = keys.Remove("account")
		_ = keys.Remove("kbsync-v1")
		entries = nil
	}
	cookies, err := newSessionCookies(entries)
	if err != nil {
		return nil, err
	}
	return &session{client: s.factory(keys, cookies, vault.MachineID), keys: keys, cookies: cookies}, nil
}

func (s *service) commit(candidate *session, vault accountVault, ctx context.Context) error {
	entries, err := candidate.cookies.snapshot()
	if err != nil {
		return err
	}
	vault.Keys, vault.Cookies = candidate.keys.snapshot(), entries
	if _, ok := vaultAccount(vault); !ok {
		return errStorage
	}
	if err = ctx.Err(); err != nil {
		return err
	}
	return s.persist(vault)
}

func (s *service) login(r request, op *operation, vault accountVault) result {
	email := strings.TrimSpace(r.Email)
	if len(email) == 0 || len(email) > 320 || !strings.Contains(email, "@") || len(r.Password) == 0 || len(r.Password) > 1024 || len(r.AuthCode) > 16 {
		return failed("invalid_request")
	}
	candidate := s.pending
	if candidate == nil || !strings.EqualFold(candidate.email, email) || r.AuthCode == "" {
		var err error
		candidate, err = s.candidate(vault, true)
		if err != nil {
			return failed("storage")
		}
		candidate.email = email
	}
	s.pending = nil
	answer, err := candidate.client.Login(appstore.LoginInput{Email: email, Password: r.Password, AuthCode: r.AuthCode})
	// Login has no Context in this upstream API. The synchronous call stays
	// active until it returns; cancellation only discards its late result.
	if op.ctx.Err() != nil {
		return failed("cancelled")
	}
	if errors.Is(err, appstore.ErrAuthCodeRequired) {
		candidate.expires = s.clock().Add(5 * time.Minute)
		s.pending = candidate
		if r.AuthCode != "" {
			return failed("auth_rejected")
		}
		return failed("auth_code_required")
	}
	if err != nil {
		return failed("login_failed")
	}
	answer.Account.Password = ""
	if !strings.EqualFold(answer.Account.Email, email) || answer.Account.PasswordToken == "" || answer.Account.DirectoryServicesID == "" {
		return failed("login_failed")
	}
	data, err := json.Marshal(answer.Account)
	if err != nil || candidate.keys.Set("account", data) != nil {
		return failed("storage")
	}
	if err = s.commit(candidate, vault, op.ctx); err != nil {
		if op.ctx.Err() != nil {
			return failed("cancelled")
		}
		return failed("storage")
	}
	return result{OK: true, Code: "ok", MaskedEmail: mask(answer.Account.Email)}
}

func validOutput(file string) bool {
	if !filepath.IsAbs(file) || filepath.Clean(file) != file || strings.ToLower(filepath.Ext(file)) != ".ipa" {
		return false
	}
	parent, err := filepath.EvalSymlinks(filepath.Dir(file))
	if err != nil {
		return false
	}
	temp, err := filepath.EvalSymlinks(os.TempDir())
	if err != nil {
		return false
	}
	relative, err := filepath.Rel(temp, parent)
	if err != nil || relative == ".." || strings.HasPrefix(relative, ".."+string(filepath.Separator)) {
		return false
	}
	stat, err := os.Stat(parent)
	if err != nil || !stat.IsDir() {
		return false
	}
	for _, candidate := range []string{file, file + ".tmp"} {
		if _, err = os.Lstat(candidate); !errors.Is(err, fs.ErrNotExist) {
			return false
		}
	}
	return true
}

func (s *service) download(r request, op *operation, vault accountVault) result {
	if r.AppStoreID <= 0 || r.VersionID <= 0 || !bundlePattern.MatchString(r.BundleID) || len(r.Name) > 1024 || !validOutput(r.OutputPath) {
		return failed("invalid_request")
	}
	if _, ok := vaultAccount(vault); !ok {
		return failed("no_account")
	}
	candidate, err := s.candidate(vault, false)
	if err != nil {
		return failed("storage")
	}
	account, err := candidate.client.AccountInfo()
	if err != nil {
		return failed("no_account")
	}
	account.Account.Password = ""
	ctx, cancel := context.WithTimeout(op.ctx, 30*time.Minute)
	defer cancel()
	complete := false
	defer func() {
		if !complete {
			_ = os.Remove(r.OutputPath)
			_ = os.Remove(r.OutputPath + ".tmp")
		}
	}()
	download, err := candidate.client.Download(appstore.DownloadInput{Context: ctx, Account: account.Account,
		App:               appstore.App{ID: r.AppStoreID, BundleID: r.BundleID, Name: r.Name},
		ExternalVersionID: strconv.FormatInt(r.VersionID, 10), Platform: appstore.PlatformIPhone, OutputPath: r.OutputPath})
	if ctx.Err() != nil {
		if op.ctx.Err() != nil {
			return failed("cancelled")
		}
		return failed("download_failed")
	}
	if errors.Is(err, appstore.ErrPasswordTokenExpired) {
		return failed("session_expired")
	}
	if errors.Is(err, appstore.ErrLicenseRequired) {
		return failed("app_not_owned")
	}
	if err != nil || download.DestinationPath != r.OutputPath {
		return failed("download_failed")
	}
	licensed := false
	for _, receipt := range download.Sinfs {
		if len(receipt.Data) > 0 {
			licensed = true
			break
		}
	}
	if !licensed {
		return failed("app_not_owned")
	}
	if err = candidate.client.ReplicateSinf(appstore.ReplicateSinfInput{PackagePath: r.OutputPath, Sinfs: download.Sinfs}); err != nil {
		return failed("download_failed")
	}
	if ctx.Err() != nil {
		if op.ctx.Err() != nil {
			return failed("cancelled")
		}
		return failed("download_failed")
	}
	stat, err := os.Lstat(r.OutputPath)
	if err != nil || !stat.Mode().IsRegular() || stat.Size() <= 0 {
		return failed("download_failed")
	}
	if os.Chmod(r.OutputPath, 0600) != nil {
		return failed("storage")
	}
	if err = s.commit(candidate, vault, op.ctx); err != nil {
		if op.ctx.Err() != nil {
			return failed("cancelled")
		}
		return failed("storage")
	}
	complete = true
	return result{OK: true, Code: "ok", Path: r.OutputPath}
}
