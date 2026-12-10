package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"time"
)

type emitFunc func(string, any)
type guest struct {
	out     chan json.RawMessage
	done    chan struct{}
	last    time.Time
	polling bool
	second  int64
	count   int
}
type match struct {
	ctx                     context.Context
	cancel                  context.CancelFunc
	assets, stateDir, token string
	emit                    emitFunc
	private, public         *http.Server
	mu                      sync.Mutex
	guests                  map[string]*guest
	origin                  string
	hosting                 bool
}

func randomToken() string {
	var value [24]byte
	if _, err := rand.Read(value[:]); err != nil {
		panic(err)
	}
	return hex.EncodeToString(value[:])
}

type limitedListener struct {
	net.Listener
	slots chan struct{}
	done  chan struct{}
	once  sync.Once
}
type limitedConn struct {
	net.Conn
	once    sync.Once
	release func()
}

func (c *limitedConn) Close() error {
	err := c.Conn.Close()
	c.once.Do(c.release)
	return err
}
func (l *limitedListener) Accept() (net.Conn, error) {
	select {
	case l.slots <- struct{}{}:
	case <-l.done:
		return nil, net.ErrClosed
	}
	conn, err := l.Listener.Accept()
	if err != nil {
		<-l.slots
		return nil, err
	}
	return &limitedConn{Conn: conn, release: func() { <-l.slots }}, nil
}
func (l *limitedListener) Close() error {
	l.once.Do(func() { close(l.done) })
	return l.Listener.Close()
}

func listen(handler http.HandlerFunc) (*http.Server, string, error) {
	l, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		return nil, "", err
	}
	server := &http.Server{Handler: handler, ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 10 * time.Second, WriteTimeout: 35 * time.Second, IdleTimeout: 10 * time.Second, MaxHeaderBytes: 8192}
	go server.Serve(&limitedListener{Listener: l, slots: make(chan struct{}, 32), done: make(chan struct{})})
	return server, l.Addr().String(), nil
}
func newMatch(assets, stateDir string, emit emitFunc) (*match, string, error) {
	ctx, cancel := context.WithCancel(context.Background())
	m := &match{ctx: ctx, cancel: cancel, assets: assets, stateDir: stateDir, emit: emit, token: randomToken(), guests: make(map[string]*guest)}
	server, addr, err := listen(m.engineFile)
	if err != nil {
		cancel()
		return nil, "", err
	}
	m.private = server
	return m, "http://" + addr + "/" + m.token + "/index.html", nil
}
func file(w http.ResponseWriter, r *http.Request, root, name, mime string) {
	data, err := os.Open(filepath.Join(root, name))
	if err != nil {
		http.NotFound(w, r)
		return
	}
	defer data.Close()
	w.Header().Set("Content-Type", mime)
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Referrer-Policy", "no-referrer")
	w.Header().Set("Cache-Control", "no-store")
	if r.Method != "HEAD" {
		io.Copy(w, data)
	}
}
func (m *match) engineFile(w http.ResponseWriter, r *http.Request) {
	if r.Method != "GET" || r.Host != r.Context().Value(http.LocalAddrContextKey).(net.Addr).String() {
		http.NotFound(w, r)
		return
	}
	name := strings.TrimPrefix(r.URL.Path, "/"+m.token+"/")
	if name != "index.html" && name != "engine.js" {
		http.NotFound(w, r)
		return
	}
	w.Header().Set("Content-Security-Policy", "default-src 'none'; script-src 'self'; worker-src blob:; connect-src https://*.peerjs.com wss://*.peerjs.com https://peerjs.com wss://peerjs.com; frame-ancestors 'none'; base-uri 'none'")
	mime := "application/javascript"
	if name == "index.html" {
		mime = "text/html; charset=utf-8"
	}
	file(w, r, filepath.Join(m.assets, "engine"), name, mime)
}

var gameRoute = regexp.MustCompile("^/game/[a-f0-9]{12}/?$")
var files = map[string]string{"index.html": "text/html; charset=utf-8", "guest.js": "application/javascript", "style.css": "text/css", "realistic.css": "text/css"}

func (m *match) serve(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Security-Policy", "frame-ancestors 'none'")
	if !strings.HasPrefix(r.URL.Path, "/bridge/") {
		if r.Method != "GET" && r.Method != "HEAD" {
			w.WriteHeader(405)
			return
		}
		name := strings.TrimPrefix(r.URL.Path, "/")
		if name == "" || gameRoute.MatchString(r.URL.Path) {
			name = "index.html"
		}
		mime, ok := files[name]
		if !ok {
			http.NotFound(w, r)
			return
		}
		file(w, r, filepath.Join(m.assets, "tunnel"), name, mime)
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	if r.Method != "POST" || r.Header.Get("Content-Type") != "application/json" {
		w.WriteHeader(400)
		return
	}
	m.mu.Lock()
	origin := m.origin
	m.mu.Unlock()
	if origin == "" || (r.Header.Get("Origin") != "" && origin != r.Header.Get("Origin")) {
		w.WriteHeader(403)
		return
	}
	var body struct {
		Session string
		Frame   json.RawMessage
	}
	data, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 16384))
	if err != nil || json.Unmarshal(data, &body) != nil {
		w.WriteHeader(400)
		return
	}
	action := strings.TrimPrefix(r.URL.Path, "/bridge/")
	m.mu.Lock()
	defer m.mu.Unlock()
	switch action {
	case "connect":
		if len(m.guests) >= 8 {
			w.WriteHeader(503)
			return
		}
		id := randomToken()
		m.guests[id] = &guest{out: make(chan json.RawMessage, 64), done: make(chan struct{}), last: time.Now()}
		m.emit("command", map[string]any{"action": "connect", "session": id})
		json.NewEncoder(w).Encode(map[string]string{"session": id})
		return
	}
	g := m.guests[body.Session]
	if g == nil {
		w.WriteHeader(404)
		return
	}
	switch action {
	case "poll":
		if g.polling {
			w.WriteHeader(409)
			return
		}
		g.polling = true
		g.last = time.Now()
		m.mu.Unlock()
		var frames = []json.RawMessage{}
		select {
		case f := <-g.out:
			frames = append(frames, f)
		case <-time.After(25 * time.Second):
		case <-g.done:
		case <-r.Context().Done():
		}
		m.mu.Lock()
		g.polling = false
		for len(g.out) > 0 {
			frames = append(frames, <-g.out)
		}
		json.NewEncoder(w).Encode(frames)
	case "send":
		if !bytes.HasPrefix(bytes.TrimSpace(body.Frame), []byte("{")) {
			w.WriteHeader(400)
			return
		}
		sec := time.Now().Unix()
		if sec != g.second {
			g.second = sec
			g.count = 0
		}
		g.count++
		if g.count > 30 {
			w.WriteHeader(429)
			return
		}
		m.emit("command", map[string]any{"action": "send", "session": body.Session, "frame": body.Frame})
		io.WriteString(w, "{}")
	case "close":
		m.drop(body.Session)
		io.WriteString(w, "{}")
	default:
		w.WriteHeader(404)
	}
}
func (m *match) drop(id string) {
	if g := m.guests[id]; g != nil {
		delete(m.guests, id)
		close(g.done)
		m.emit("command", map[string]string{"action": "close", "session": id})
	}
}
func (m *match) send(id string, frame json.RawMessage) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if g := m.guests[id]; g != nil {
		select {
		case g.out <- frame:
		default:
			m.drop(id)
		}
	}
}
func (m *match) close() {
	m.cancel()
	m.private.Close()
	m.mu.Lock()
	public := m.public
	for id := range m.guests {
		m.drop(id)
	}
	m.mu.Unlock()
	if public != nil {
		public.Close()
	}
}
