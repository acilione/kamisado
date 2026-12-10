package main

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestPrivateAndGuestRoutes(t *testing.T) {
	dir := t.TempDir()
	os.Mkdir(filepath.Join(dir, "engine"), 0700)
	os.WriteFile(filepath.Join(dir, "engine", "index.html"), []byte("private"), 0600)
	m, url, err := newMatch(dir, dir, func(string, any) {})
	if err != nil {
		t.Fatal(err)
	}
	defer m.close()
	r, err := http.Get(url)
	if err != nil {
		t.Fatal(err)
	}
	data, _ := io.ReadAll(r.Body)
	r.Body.Close()
	if string(data) != "private" {
		t.Fatal("engine file unavailable")
	}
	m.origin = "https://test-host.tunnl.gg"
	request := func(route, origin, body string) *httptest.ResponseRecorder {
		req := httptest.NewRequest("POST", route, strings.NewReader(body))
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Origin", origin)
		w := httptest.NewRecorder()
		m.serve(w, req)
		return w
	}
	if request("/bridge/connect", "https://elsewhere.test", "{}").Code != 403 {
		t.Fatal("foreign origin accepted")
	}
	response := request("/bridge/connect", m.origin, "{}")
	var session struct{ Session string }
	json.Unmarshal(response.Body.Bytes(), &session)
	if response.Code != 200 || len(session.Session) < 32 {
		t.Fatal("missing session")
	}
	m.send(session.Session, json.RawMessage(`{"kind":"connected"}`))
	body := `{"session":"` + session.Session + `"}`
	if result := request("/bridge/poll", m.origin, body); !strings.Contains(result.Body.String(), "connected") {
		t.Fatal("missing frame")
	}
	request("/bridge/close", m.origin, body)
	if request("/bridge/poll", m.origin, body).Code != 404 {
		t.Fatal("closed session survived")
	}
	w := httptest.NewRecorder()
	m.serve(w, httptest.NewRequest("GET", url, nil))
	if w.Code != 404 {
		t.Fatal("private engine visible through public listener")
	}
}
