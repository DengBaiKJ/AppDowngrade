package main

import (
	"encoding/json"
	"net/http"
	"net/http/cookiejar"
	"net/url"
	"sort"
	"strings"
	"sync"
	"time"

	"golang.org/x/net/publicsuffix"
)

type savedCookie struct {
	Origin string      `json:"origin"`
	Cookie http.Cookie `json:"cookie"`
}
type sessionCookies struct {
	mu       sync.Mutex
	jar      *cookiejar.Jar
	entries  map[string]savedCookie
	overflow bool
}

func appleOrigin(u *url.URL) bool {
	if u == nil || u.Scheme != "https" || u.User != nil || (u.Port() != "" && u.Port() != "443") {
		return false
	}
	host := strings.ToLower(u.Hostname())
	return host == "apple.com" || strings.HasSuffix(host, ".apple.com")
}

func newSessionCookies(entries []savedCookie) (*sessionCookies, error) {
	if len(entries) > 256 {
		return nil, errStorage
	}
	jar, err := cookiejar.New(&cookiejar.Options{PublicSuffixList: publicsuffix.List})
	if err != nil {
		return nil, errStorage
	}
	s := &sessionCookies{jar: jar, entries: make(map[string]savedCookie)}
	for _, entry := range entries {
		u, err := url.Parse(entry.Origin)
		if err != nil || !appleOrigin(u) {
			return nil, errStorage
		}
		if !entry.Cookie.Expires.IsZero() && !entry.Cookie.Expires.After(time.Now()) {
			continue
		}
		s.SetCookies(u, []*http.Cookie{&entry.Cookie})
	}
	if s.overflow {
		return nil, errStorage
	}
	return s, nil
}

func (*sessionCookies) Save() error { return nil }
func (s *sessionCookies) Cookies(u *url.URL) []*http.Cookie {
	if !appleOrigin(u) {
		return nil
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.jar.Cookies(u)
}

func (s *sessionCookies) SetCookies(u *url.URL, cookies []*http.Cookie) {
	if !appleOrigin(u) {
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, input := range cookies {
		if input == nil || input.Name == "" {
			continue
		}
		encoded, err := json.Marshal(input)
		if err != nil || len(encoded) > 32768 {
			s.overflow = true
			continue
		}
		c := *input
		domain := strings.ToLower(strings.TrimPrefix(c.Domain, "."))
		host := strings.ToLower(u.Hostname())
		if domain != "" && (domain != "apple.com" && !strings.HasSuffix(domain, ".apple.com") || host != domain && !strings.HasSuffix(host, "."+domain)) {
			continue
		}
		if domain == "" {
			domain = host
		}
		if c.Path == "" || !strings.HasPrefix(c.Path, "/") {
			c.Path = "/"
			if index := strings.LastIndex(u.Path, "/"); index > 0 {
				c.Path = u.Path[:index]
			}
		}
		key := domain + "\n" + c.Path + "\n" + c.Name
		if c.MaxAge > 0 {
			c.Expires = time.Now().Add(time.Duration(c.MaxAge) * time.Second)
		}
		s.jar.SetCookies(u, []*http.Cookie{&c})
		if c.MaxAge < 0 || (!c.Expires.IsZero() && !c.Expires.After(time.Now())) {
			delete(s.entries, key)
			continue
		}
		if _, exists := s.entries[key]; !exists && len(s.entries) >= 256 {
			s.overflow = true
			continue
		}
		c.MaxAge = 0
		c.Raw, c.RawExpires, c.Unparsed = "", "", nil
		s.entries[key] = savedCookie{Origin: "https://" + u.Host + c.Path, Cookie: c}
	}
}

func (s *sessionCookies) snapshot() ([]savedCookie, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.overflow {
		return nil, errStorage
	}
	keys := make([]string, 0, len(s.entries))
	for key, entry := range s.entries {
		if !entry.Cookie.Expires.IsZero() && !entry.Cookie.Expires.After(time.Now()) {
			delete(s.entries, key)
			continue
		}
		keys = append(keys, key)
	}
	sort.Strings(keys)
	entries := make([]savedCookie, 0, len(keys))
	for _, key := range keys {
		entries = append(entries, s.entries[key])
	}
	encoded, err := json.Marshal(entries)
	if err != nil || len(encoded) > 256*1024 {
		return nil, errStorage
	}
	return entries, nil
}
