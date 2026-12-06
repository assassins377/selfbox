// Package api implements the MBX v1 relay HTTP API (docs/protocol.md).
package api

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/go-chi/httprate"
	"github.com/rs/zerolog"

	"github.com/assassins377/selfbox/server/internal/blob"
	"github.com/assassins377/selfbox/server/internal/config"
	"github.com/assassins377/selfbox/server/internal/notify"
	"github.com/assassins377/selfbox/server/internal/store"
)

// ProtoVersion is the MBX protocol major version served by this relay.
const ProtoVersion = 1

// ServerVersion is the relayd build version.
var ServerVersion = "0.1.0"

// Server bundles dependencies of the HTTP handlers.
type Server struct {
	Cfg   config.Config
	Store *store.Store
	Blobs *blob.Store
	Hub   *notify.Hub
	Log   zerolog.Logger

	locks [64]sync.Mutex
}

// New builds a Server.
func New(cfg config.Config, st *store.Store, bl *blob.Store, hub *notify.Hub, log zerolog.Logger) *Server {
	return &Server{Cfg: cfg, Store: st, Blobs: bl, Hub: hub, Log: log}
}

type ctxKey int

const principalKey ctxKey = 1

func principal(r *http.Request) store.Principal {
	p, _ := r.Context().Value(principalKey).(store.Principal)
	return p
}

// Handler returns the root HTTP handler (prefix routes + /healthz).
func (s *Server) Handler() http.Handler {
	r := chi.NewRouter()
	r.Use(s.recoverer, s.accessLog)
	r.Get("/healthz", func(w http.ResponseWriter, r *http.Request) {
		if err := s.Store.DB.PingContext(r.Context()); err != nil {
			writeErr(w, http.StatusServiceUnavailable, "db_unavailable", "database ping failed")
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"ok": true})
	})
	r.Route(s.Cfg.PathPrefix, func(r chi.Router) {
		if s.Cfg.ExposeVersion {
			r.Get("/version", func(w http.ResponseWriter, r *http.Request) {
				writeJSON(w, http.StatusOK, map[string]any{"proto": ProtoVersion, "server": ServerVersion})
			})
		}
		// Unauthenticated endpoints, rate limited per client IP.
		r.Group(func(r chi.Router) {
			r.Use(httprate.Limit(s.Cfg.RateAuthPerMin, time.Minute,
				httprate.WithKeyFuncs(func(r *http.Request) (string, error) { return s.clientIP(r), nil }),
				httprate.WithLimitHandler(func(w http.ResponseWriter, r *http.Request) {
					w.Header().Set("Retry-After", "60")
					writeErr(w, http.StatusTooManyRequests, "rate_limited", "too many auth requests")
				})))
			r.Post("/auth/challenge", s.handleChallenge)
			r.Post("/auth/token", s.handleToken)
			r.Post("/spaces", s.handleCreateSpace)
			r.Post("/devices/join", s.handleJoin)
		})
		// Reverse pairing mailbox: opaque blobs only, separate per-IP limits.
		r.Group(func(r chi.Router) {
			r.Use(s.ipLimit(s.Cfg.RatePairCreate, "too many pairing requests"))
			r.Post("/pair/requests", s.handlePairCreate)
		})
		r.Group(func(r chi.Router) {
			r.Use(s.ipLimit(s.Cfg.RatePairPoll, "too many pairing polls"))
			r.Get("/pair/requests/{rid}", s.handlePairGet)
		})
		r.Group(func(r chi.Router) {
			r.Use(s.requireAuth)
			r.Post("/pair/requests/{rid}/deliver", s.handlePairDeliver)
			r.Post("/invites", s.handleInvite)
			r.Get("/devices", s.handleListDevices)
			r.Delete("/devices/{device_id}", s.handleRevoke)
			r.Post("/items", s.handleCreateItem)
			r.Get("/items/{item_id}", s.handleGetItem)
			r.Delete("/items/{item_id}", s.handleDeleteItem)
			r.Put("/items/{item_id}/chunks/{n}", s.handlePutChunk)
			r.Get("/items/{item_id}/chunks/{n}", s.handleGetChunk)
			r.Post("/items/{item_id}/commit", s.handleCommit)
			r.Post("/items/{item_id}/ack", s.handleAck)
			r.Get("/feed", s.handleFeed)
			r.Get("/events", s.handleEvents)
		})
	})
	r.NotFound(func(w http.ResponseWriter, r *http.Request) {
		writeErr(w, http.StatusNotFound, "not_found", "no such endpoint")
	})
	r.MethodNotAllowed(func(w http.ResponseWriter, r *http.Request) {
		writeErr(w, http.StatusMethodNotAllowed, "method_not_allowed", "method not allowed")
	})
	return r
}

// ipLimit is a per-client-IP rate limiter answering 429 + Retry-After.
func (s *Server) ipLimit(n int, msg string) func(http.Handler) http.Handler {
	return httprate.Limit(n, time.Minute,
		httprate.WithKeyFuncs(func(r *http.Request) (string, error) { return s.clientIP(r), nil }),
		httprate.WithLimitHandler(func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Retry-After", "60")
			writeErr(w, http.StatusTooManyRequests, "rate_limited", msg)
		}))
}

// clientIP returns the peer IP, or the LAST X-Forwarded-For element when
// RELAY_TRUST_PROXY is set (nginx must overwrite XFF with $remote_addr).
func (s *Server) clientIP(r *http.Request) string {
	if s.Cfg.TrustProxy {
		if xff := r.Header.Get("X-Forwarded-For"); xff != "" {
			parts := strings.Split(xff, ",")
			return strings.TrimSpace(parts[len(parts)-1])
		}
	}
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}

func (s *Server) requireAuth(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := r.Header.Get("Authorization")
		tok, ok := strings.CutPrefix(h, "Bearer ")
		if !ok || tok == "" {
			writeErr(w, http.StatusUnauthorized, "unauthorized", "missing bearer token")
			return
		}
		p, err := s.Store.Authenticate(r.Context(), strings.TrimSpace(tok))
		switch {
		case errors.Is(err, store.ErrRevoked):
			writeErr(w, http.StatusForbidden, "device_revoked", "device has been revoked")
			return
		case errors.Is(err, store.ErrForbidden):
			writeErr(w, http.StatusUnauthorized, "unauthorized", "invalid or expired token")
			return
		case err != nil:
			s.internal(w, r, err)
			return
		}
		next.ServeHTTP(w, r.WithContext(context.WithValue(r.Context(), principalKey, p)))
	})
}

// --- response helpers ---

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

func writeErr(w http.ResponseWriter, code int, errCode, msg string) {
	writeJSON(w, code, map[string]any{"error": errCode, "message": msg})
}

func (s *Server) internal(w http.ResponseWriter, r *http.Request, err error) {
	s.Log.Error().Err(err).Str("route", routePattern(r)).Msg("internal error")
	writeErr(w, http.StatusInternalServerError, "internal", "internal server error")
}

// decode reads a JSON body (max 1 MiB) into v.
func decode(w http.ResponseWriter, r *http.Request, v any) bool {
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20))
	if err := dec.Decode(v); err != nil {
		writeErr(w, http.StatusBadRequest, "bad_json", fmt.Sprintf("invalid JSON body: %v", err))
		return false
	}
	return true
}

// --- middleware ---

type statusWriter struct {
	http.ResponseWriter
	code  int
	bytes int64
}

func (sw *statusWriter) WriteHeader(code int) {
	if sw.code == 0 {
		sw.code = code
	}
	sw.ResponseWriter.WriteHeader(code)
}

func (sw *statusWriter) Write(b []byte) (int, error) {
	if sw.code == 0 {
		sw.code = http.StatusOK
	}
	n, err := sw.ResponseWriter.Write(b)
	sw.bytes += int64(n)
	return n, err
}

func (sw *statusWriter) Flush() {
	if f, ok := sw.ResponseWriter.(http.Flusher); ok {
		f.Flush()
	}
}

func (sw *statusWriter) Hijack() (net.Conn, *bufio.ReadWriter, error) {
	hj, ok := sw.ResponseWriter.(http.Hijacker)
	if !ok {
		return nil, nil, errors.New("hijack not supported")
	}
	if sw.code == 0 {
		sw.code = http.StatusSwitchingProtocols
	}
	return hj.Hijack()
}

func (sw *statusWriter) Unwrap() http.ResponseWriter { return sw.ResponseWriter }

func routePattern(r *http.Request) string {
	if rc := chi.RouteContext(r.Context()); rc != nil && rc.RoutePattern() != "" {
		return rc.RoutePattern()
	}
	return "unmatched"
}

// accessLog logs method, route pattern (no ids, no query, no headers), status and timing.
// Never log Authorization, tokens, bodies or query strings.
func (s *Server) accessLog(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		sw := &statusWriter{ResponseWriter: w}
		next.ServeHTTP(sw, r)
		s.Log.Info().Str("method", r.Method).Str("route", routePattern(r)).Int("status", sw.code).
			Int64("bytes", sw.bytes).Dur("dur", time.Since(start)).Str("ip", s.clientIP(r)).Msg("http")
	})
}

func (s *Server) recoverer(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		defer func() {
			if v := recover(); v != nil {
				if v == http.ErrAbortHandler {
					panic(v)
				}
				s.Log.Error().Interface("panic", v).Str("route", routePattern(r)).Msg("panic")
				writeErr(w, http.StatusInternalServerError, "internal", "internal server error")
			}
		}()
		next.ServeHTTP(w, r)
	})
}
