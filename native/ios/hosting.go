package main

import (
	"context"
	"encoding/json"
	"github.com/cloudflare/cloudflared/cmd/cloudflared/tunnel"
	"github.com/cloudflare/cloudflared/kamisado/relay"
	"github.com/rs/zerolog"
	"io"
	"net"
	"regexp"
	"strconv"
	"sync"
	"time"
)

var quickURL = regexp.MustCompile(`https://[a-z0-9]+(?:-[a-z0-9]+)+\.trycloudflare\.com\b`)

type registration struct {
	mu         sync.Mutex
	address    string
	registered bool
	once       sync.Once
	ready      func(string)
}

func (r *registration) Write(p []byte) (int, error) {
	var line struct{ Message string }
	if json.Unmarshal(p, &line) == nil {
		r.mu.Lock()
		defer r.mu.Unlock()
		if u := quickURL.FindString(line.Message); u != "" {
			r.address = u
		}
		if line.Message == "Registered tunnel connection" {
			r.registered = true
		}
		if r.registered && r.address != "" {
			r.once.Do(func() { r.ready(r.address) })
		}
	}
	return len(p), nil
}

func (m *match) host(provider string) {
	m.mu.Lock()
	if m.hosting || m.ctx.Err() != nil {
		m.mu.Unlock()
		return
	}
	m.hosting = true
	m.mu.Unlock()
	go func() {
		server, addr, err := listen(m.serve)
		if err != nil {
			m.emit("failed", "Could not start the game listener.")
			return
		}
		defer server.Close()
		m.mu.Lock()
		m.public = server
		m.mu.Unlock()
		ctx, cancel := context.WithCancel(m.ctx)
		defer cancel()
		timer := time.AfterFunc(65*time.Second, cancel)
		defer timer.Stop()
		ready := func(origin string) {
			if ctx.Err() != nil {
				return
			}
			timer.Stop()
			m.mu.Lock()
			first := m.origin == ""
			m.origin = origin
			m.mu.Unlock()
			if first {
				m.emit("hosted", origin)
			} else {
				m.emit("notice", "Invitation service reconnected.")
			}
		}
		go func() {
			tick := time.NewTicker(15 * time.Second)
			defer tick.Stop()
			for {
				select {
				case <-ctx.Done():
					return
				case now := <-tick.C:
					m.mu.Lock()
					for id, g := range m.guests {
						if now.Sub(g.last) > time.Minute {
							m.drop(id)
						}
					}
					m.mu.Unlock()
				}
			}
		}()
		if provider == "tunnl" {
			_, raw, _ := net.SplitHostPort(addr)
			port, _ := strconv.Atoi(raw)
			err = relay.Run(ctx, port, m.stateDir, func(kind, value string) {
				if kind == "ready" {
					ready(value)
				} else {
					m.emit("notice", "Reconnecting to tunnl.gg…")
				}
			})
		} else {
			// Consume only registration messages. Invitation addresses stay out of device logs.
			log := zerolog.New(io.Writer(&registration{ready: ready}))
			err = tunnel.MobileQuickTunnel(ctx, "http://"+addr, &log)
		}
		if m.ctx.Err() == nil {
			reason := "The invitation service disconnected. Retry or choose the other service."
			if provider == "tunnl" && err != nil && ctx.Err() == nil {
				reason = err.Error()
			}
			m.emit("failed", reason)
		}
	}()
}
