package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/majd/ipatool/v2/pkg/appstore"
)

const (
	op1 = "aaaaaaaa-0000-0000-0000-000000000001"
	op2 = "aaaaaaaa-0000-0000-0000-000000000002"
	op3 = "aaaaaaaa-0000-0000-0000-000000000003"
)

type memoryBacking struct {
	mu        sync.Mutex
	data      []byte
	failWrite bool
}

func (b *memoryBacking) Read() ([]byte, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	if len(b.data) == 0 {
		return nil, errMissing
	}
	return append([]byte(nil), b.data...), nil
}
func (b *memoryBacking) Write(data []byte) error {
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.failWrite {
		return errStorage
	}
	b.data = append([]byte(nil), data...)
	return nil
}

type fakeApple struct {
	keys      *memoryKeys
	login     func(appstore.LoginInput) (appstore.LoginOutput, error)
	download  func(appstore.DownloadInput) (appstore.DownloadOutput, error)
	replicate func(appstore.ReplicateSinfInput) error
}

func (a *fakeApple) Login(input appstore.LoginInput) (appstore.LoginOutput, error) {
	if a.login != nil {
		return a.login(input)
	}
	return appstore.LoginOutput{Account: testAccount(input.Email)}, nil
}
func (a *fakeApple) AccountInfo() (appstore.AccountInfoOutput, error) {
	data, err := a.keys.Get("account")
	if err != nil {
		return appstore.AccountInfoOutput{}, err
	}
	var account appstore.Account
	err = json.Unmarshal(data, &account)
	return appstore.AccountInfoOutput{Account: account}, err
}
func (a *fakeApple) Download(input appstore.DownloadInput) (appstore.DownloadOutput, error) {
	return a.download(input)
}
func (a *fakeApple) ReplicateSinf(input appstore.ReplicateSinfInput) error {
	if a.replicate != nil {
		return a.replicate(input)
	}
	return nil
}
func testAccount(email string) appstore.Account {
	return appstore.Account{Email: email, PasswordToken: "fixture-token", DirectoryServicesID: "123", StoreFront: "143465", Password: "must-not-persist"}
}
func authenticated(t *testing.T, factory clientFactory) (*service, *memoryBacking) {
	t.Helper()
	b := &memoryBacking{}
	s := newService(b, factory)
	vault, err := s.load()
	if err != nil {
		t.Fatal(err)
	}
	keys := cloneKeys(nil)
	data, _ := json.Marshal(testAccount("old@example.invalid"))
	if err = keys.Set("account", data); err != nil {
		t.Fatal(err)
	}
	vault.Keys = keys.snapshot()
	if err = s.persist(vault); err != nil {
		t.Fatal(err)
	}
	return s, b
}
func downloadRequest(t *testing.T, id string) request {
	t.Helper()
	return request{OperationID: id, Action: "download", AppStoreID: 123456, VersionID: 987654,
		BundleID: "example.fixture", Name: "Fixture", OutputPath: filepath.Join(t.TempDir(), "original.ipa")}
}
func fixtureDownload(input appstore.DownloadInput) (appstore.DownloadOutput, error) {
	if err := os.WriteFile(input.OutputPath, []byte("synthetic package; Swift verifies archive identity separately"), 0600); err != nil {
		return appstore.DownloadOutput{}, err
	}
	return appstore.DownloadOutput{DestinationPath: input.OutputPath, Sinfs: []appstore.Sinf{{Data: []byte("fixture-receipt")}}}, nil
}

func TestEmptyStatusDoesNotInitializeAppleClient(t *testing.T) {
	b := &memoryBacking{}
	s := newService(b, func(*memoryKeys, *sessionCookies, string) appleClient {
		t.Fatal("unexpected network client")
		return nil
	})
	got := s.handle(request{OperationID: op1, Action: "status"})
	if !got.OK || got.Code != "no_account" {
		t.Fatalf("unexpected status: %+v", got)
	}
	data, _ := b.Read()
	if bytes.Contains(data, []byte("password")) {
		t.Fatal("unexpected credential")
	}
}

func TestLoginFailureKeepsPreviousVault(t *testing.T) {
	s, b := authenticated(t, func(keys *memoryKeys, _ *sessionCookies, _ string) appleClient {
		return &fakeApple{keys: keys, login: func(input appstore.LoginInput) (appstore.LoginOutput, error) {
			data, _ := json.Marshal(testAccount(input.Email))
			_ = keys.Set("account", data)
			return appstore.LoginOutput{}, errors.New("fixture raw error must not escape")
		}}
	})
	before, _ := b.Read()
	got := s.handle(request{OperationID: op1, Action: "login", Email: "new@example.invalid", Password: "fixture-password"})
	after, _ := b.Read()
	if got.OK || got.Code != "login_failed" || !bytes.Equal(before, after) {
		t.Fatalf("failed login changed account: %+v", got)
	}
}

func TestVerificationReusesClientAndStripsPassword(t *testing.T) {
	count, calls := 0, 0
	u, _ := url.Parse("https://idmsa.apple.com/authenticate")
	b := &memoryBacking{}
	s := newService(b, func(keys *memoryKeys, jar *sessionCookies, _ string) appleClient {
		count++
		return &fakeApple{keys: keys, login: func(input appstore.LoginInput) (appstore.LoginOutput, error) {
			calls++
			if calls == 1 {
				jar.SetCookies(u, []*http.Cookie{{Name: "fixture", Value: "cookie", Secure: true}})
				return appstore.LoginOutput{}, appstore.ErrAuthCodeRequired
			}
			if input.AuthCode != "123456" || len(jar.Cookies(u)) != 1 {
				t.Fatal("verification session was replaced")
			}
			return appstore.LoginOutput{Account: testAccount(input.Email)}, nil
		}}
	})
	r := request{OperationID: op1, Action: "login", Email: "user@example.invalid", Password: "typed-fixture-password"}
	if got := s.handle(r); got.Code != "auth_code_required" {
		t.Fatalf("%+v", got)
	}
	r.OperationID, r.AuthCode = op2, "123456"
	if got := s.handle(r); !got.OK || got.Code != "ok" || got.MaskedEmail != "u••••@example.invalid" {
		t.Fatalf("%+v", got)
	}
	data, _ := b.Read()
	if count != 1 || bytes.Contains(data, []byte("typed-fixture-password")) || bytes.Contains(data, []byte("must-not-persist")) {
		t.Fatal("client replacement or password persisted")
	}
	vault, err := s.load()
	if err != nil {
		t.Fatal(err)
	}
	var account appstore.Account
	if json.Unmarshal(vault.Keys["account"], &account) != nil || account.Password != "" {
		t.Fatal("account password persisted")
	}
}

func TestLateCancelledLoginDoesNotCommit(t *testing.T) {
	started, release := make(chan struct{}), make(chan struct{})
	s, b := authenticated(t, func(keys *memoryKeys, _ *sessionCookies, _ string) appleClient {
		return &fakeApple{keys: keys, login: func(input appstore.LoginInput) (appstore.LoginOutput, error) {
			close(started)
			<-release
			return appstore.LoginOutput{Account: testAccount(input.Email)}, nil
		}}
	})
	before, _ := b.Read()
	done := make(chan result, 1)
	go func() {
		done <- s.handle(request{OperationID: op1, Action: "login", Email: "new@example.invalid", Password: "fixture"})
	}()
	<-started
	s.cancel(op1)
	select {
	case <-done:
		t.Fatal("login pretended to stop before upstream returned")
	default:
	}
	if got := s.handle(request{OperationID: op2, Action: "status"}); got.Code != "busy" {
		t.Fatalf("%+v", got)
	}
	close(release)
	if got := <-done; got.Code != "cancelled" {
		t.Fatalf("%+v", got)
	}
	after, _ := b.Read()
	if !bytes.Equal(before, after) {
		t.Fatal("cancelled login committed")
	}
}

func TestCancellationBeforeRegistrationAndStaleID(t *testing.T) {
	started := make(chan struct{})
	s, _ := authenticated(t, func(keys *memoryKeys, _ *sessionCookies, _ string) appleClient {
		return &fakeApple{keys: keys, download: func(input appstore.DownloadInput) (appstore.DownloadOutput, error) {
			_ = os.WriteFile(input.OutputPath, []byte("partial"), 0600)
			close(started)
			<-input.Context.Done()
			return appstore.DownloadOutput{}, input.Context.Err()
		}}
	})
	s.cancel(op1)
	if got := s.handle(downloadRequest(t, op1)); got.Code != "cancelled" {
		t.Fatalf("%+v", got)
	}
	r := downloadRequest(t, op2)
	done := make(chan result, 1)
	go func() { done <- s.handle(r) }()
	<-started
	s.cancel(op1)
	select {
	case <-done:
		t.Fatal("old operation cancelled new request")
	default:
	}
	s.cancel(op2)
	if got := <-done; got.Code != "cancelled" {
		t.Fatalf("%+v", got)
	}
	if _, err := os.Stat(r.OutputPath); !os.IsNotExist(err) {
		t.Fatal("partial output retained")
	}
}

func TestDownloadUsesExactIDsAndDoesNotInstall(t *testing.T) {
	replicated := 0
	s, _ := authenticated(t, func(keys *memoryKeys, _ *sessionCookies, _ string) appleClient {
		return &fakeApple{keys: keys, download: func(input appstore.DownloadInput) (appstore.DownloadOutput, error) {
			if input.App.ID != 123456 || input.App.BundleID != "example.fixture" || input.ExternalVersionID != "987654" || input.Platform != appstore.PlatformIPhone {
				t.Fatal("selection changed")
			}
			if input.Account.Password != "" {
				t.Fatal("download received password")
			}
			return fixtureDownload(input)
		}, replicate: func(input appstore.ReplicateSinfInput) error { replicated++; return nil }}
	})
	r := downloadRequest(t, op1)
	got := s.handle(r)
	if !got.OK || got.Path != r.OutputPath || replicated != 1 {
		t.Fatalf("%+v", got)
	}
}

func TestDownloadFailureNeverFallsBackOrLeavesPackage(t *testing.T) {
	for _, sample := range []struct {
		name, code string
		err        error
		licensed   bool
	}{
		{"missing license", "app_not_owned", appstore.ErrLicenseRequired, false},
		{"expired", "session_expired", appstore.ErrPasswordTokenExpired, false},
		{"server error", "download_failed", errors.New("fixture private response"), false},
		{"no receipt", "app_not_owned", nil, false},
	} {
		t.Run(sample.name, func(t *testing.T) {
			calls := 0
			s, _ := authenticated(t, func(keys *memoryKeys, _ *sessionCookies, _ string) appleClient {
				return &fakeApple{keys: keys, download: func(input appstore.DownloadInput) (appstore.DownloadOutput, error) {
					calls++
					_ = os.WriteFile(input.OutputPath, []byte("fixture"), 0600)
					return appstore.DownloadOutput{DestinationPath: input.OutputPath}, sample.err
				}}
			})
			r := downloadRequest(t, op1)
			got := s.handle(r)
			if got.OK || got.Code != sample.code || calls != 1 {
				t.Fatalf("%+v calls=%d", got, calls)
			}
			if _, err := os.Stat(r.OutputPath); !os.IsNotExist(err) {
				t.Fatal("failed file published")
			}
		})
	}
}

func TestStorageFailureCannotPublishSuccess(t *testing.T) {
	s, b := authenticated(t, func(keys *memoryKeys, _ *sessionCookies, _ string) appleClient {
		return &fakeApple{keys: keys, download: fixtureDownload}
	})
	b.failWrite = true
	r := downloadRequest(t, op1)
	if got := s.handle(r); got.OK || got.Code != "storage" {
		t.Fatalf("%+v", got)
	}
	if _, err := os.Stat(r.OutputPath); !os.IsNotExist(err) {
		t.Fatal("uncommitted package retained")
	}
}

func TestOutputCannotOverwriteExistingFile(t *testing.T) {
	s, _ := authenticated(t, func(*memoryKeys, *sessionCookies, string) appleClient { t.Fatal("unexpected network"); return nil })
	r := downloadRequest(t, op1)
	_ = os.WriteFile(r.OutputPath, []byte("keep"), 0600)
	if got := s.handle(r); got.Code != "invalid_request" {
		t.Fatalf("%+v", got)
	}
	data, _ := os.ReadFile(r.OutputPath)
	if string(data) != "keep" {
		t.Fatal("existing file modified")
	}
}

func TestLogoutRetainsOnlyInstallationIdentity(t *testing.T) {
	s, _ := authenticated(t, nil)
	before, _ := s.load()
	if got := s.handle(request{OperationID: op1, Action: "logout"}); !got.OK {
		t.Fatalf("%+v", got)
	}
	after, _ := s.load()
	if after.MachineID != before.MachineID || len(after.Keys) != 0 || len(after.Cookies) != 0 {
		t.Fatal("logout state invalid")
	}
}

func TestCookiesRemainAppleScopedAndDoNotExtendExpiry(t *testing.T) {
	jar, _ := newSessionCookies(nil)
	u, _ := url.Parse("https://idmsa.apple.com/account/login")
	evil, _ := url.Parse("https://example.invalid/")
	jar.SetCookies(evil, []*http.Cookie{{Name: "bad", Value: "fixture"}})
	jar.SetCookies(u, []*http.Cookie{{Name: "good", Value: "fixture", MaxAge: 60, Secure: true}, {Name: "wrong", Value: "fixture", Domain: "example.invalid"}})
	entries, err := jar.snapshot()
	if err != nil || len(entries) != 1 {
		t.Fatal("cookie scope incorrect")
	}
	expiry := entries[0].Cookie.Expires
	if entries[0].Cookie.MaxAge != 0 || !strings.HasPrefix(entries[0].Origin, "https://idmsa.apple.com/") {
		t.Fatal("invalid cookie persistence")
	}
	restored, err := newSessionCookies(entries)
	if err != nil {
		t.Fatal(err)
	}
	again, _ := restored.snapshot()
	if len(again) != 1 || !again[0].Cookie.Expires.Equal(expiry) {
		t.Fatal("cookie lifetime changed")
	}
	if len(restored.Cookies(evil)) != 0 {
		t.Fatal("cookie escaped Apple origin")
	}
}

func TestCancelSetIsBoundedAndInvalidIDsIgnored(t *testing.T) {
	s := newService(&memoryBacking{}, nil)
	s.cancel("invalid")
	if len(s.cancelled) != 0 {
		t.Fatal("invalid cancel registered")
	}
	for n := 0; n < 140; n++ {
		s.cancel(strings.Replace(op1, "000000000001", fmtID(n), 1))
	}
	if len(s.cancelled) > 128 {
		t.Fatal("cancel entries unbounded")
	}
	s.clock = func() time.Time { return time.Now().Add(11 * time.Minute) }
	s.cancel(op3)
	if len(s.cancelled) != 1 {
		t.Fatal("old cancel entries not expired")
	}
}
func fmtID(n int) string {
	return strings.Repeat("0", 10) + string("0123456789abcdef"[(n/16)%16]) + string("0123456789abcdef"[n%16])
}
