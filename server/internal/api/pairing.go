package api

import (
	"errors"
	"net/http"
	"regexp"
	"strconv"
	"time"

	"github.com/go-chi/chi/v5"

	"github.com/assassins377/selfbox/server/internal/auth"
	"github.com/assassins377/selfbox/server/internal/store"
)

// Reverse pairing mailbox (docs/protocol.md §2.2). The relay only stores two
// opaque blobs per request id and never learns K_space, names or invite tokens.

const (
	maxPairReqBytes  = 1 << 10
	maxPairRespBytes = 4 << 10
	pairPollStep     = 400 * time.Millisecond
)

// rid: 6 chars of lowercase Crockford base32 (no i, l, o, u).
var pairRID = regexp.MustCompile(`^[0-9a-hjkmnp-tv-z]{6}$`)

func (s *Server) handlePairCreate(w http.ResponseWriter, r *http.Request) {
	var req struct {
		RID string `json:"rid"`
		Req string `json:"req"`
	}
	if !decode(w, r, &req) {
		return
	}
	if !pairRID.MatchString(req.RID) {
		writeErr(w, http.StatusBadRequest, "bad_pair_id", "rid must be 6 lowercase Crockford base32 chars")
		return
	}
	blob, err := auth.DecodeB64(req.Req)
	if err != nil || len(blob) == 0 || len(blob) > maxPairReqBytes {
		writeErr(w, http.StatusBadRequest, "bad_pair_req", "req must be base64url, 1..1024 bytes")
		return
	}
	err = s.Store.CreatePairRequest(r.Context(), req.RID, blob, s.Cfg.PairTTL, s.Cfg.PairMaxPending)
	switch {
	case errors.Is(err, store.ErrConflict):
		writeErr(w, http.StatusConflict, "pair_exists", "pairing id already in use")
	case errors.Is(err, store.ErrCapacity):
		w.Header().Set("Retry-After", "60")
		writeErr(w, http.StatusTooManyRequests, "pair_capacity", "too many pending pairing requests")
	case err != nil:
		s.internal(w, r, err)
	default:
		writeJSON(w, http.StatusCreated, map[string]any{"expires_in": int(s.Cfg.PairTTL / time.Second)})
	}
}

func pairJSON(p *store.PairRequest, now int64) map[string]any {
	out := map[string]any{
		"req":        auth.EncodeB64(p.Req),
		"delivered":  p.DeliveredAt != nil,
		"expires_in": max(p.ExpiresAt-now, 0),
	}
	if p.Resp != nil {
		out["resp"] = auth.EncodeB64(p.Resp)
	}
	return out
}

// handlePairGet returns the request (and the response once delivered).
// With ?wait=N it long-polls (max MaxLongPoll) until a response arrives.
// Everything returned is ciphertext, so reads are unauthenticated (rate limited).
func (s *Server) handlePairGet(w http.ResponseWriter, r *http.Request) {
	rid := chi.URLParam(r, "rid")
	if !pairRID.MatchString(rid) {
		writeErr(w, http.StatusNotFound, "not_found", "no such pairing request")
		return
	}
	wait := time.Duration(0)
	if v := r.URL.Query().Get("wait"); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil || n < 0 {
			writeErr(w, http.StatusBadRequest, "bad_wait", "wait must be a non-negative integer (seconds)")
			return
		}
		wait = min(time.Duration(n)*time.Second, s.Cfg.MaxLongPoll)
	}
	deadline := time.Now().Add(wait)
	for {
		p, err := s.Store.GetPairRequest(r.Context(), rid)
		switch {
		case errors.Is(err, store.ErrNotFound):
			writeErr(w, http.StatusNotFound, "not_found", "no such pairing request")
			return
		case err != nil:
			s.internal(w, r, err)
			return
		}
		if p.Resp != nil || !time.Now().Before(deadline) {
			writeJSON(w, http.StatusOK, pairJSON(p, s.Store.Now().Unix()))
			return
		}
		select {
		case <-r.Context().Done():
			return
		case <-time.After(pairPollStep):
		}
	}
}

// handlePairDeliver stores the encrypted response exactly once.
func (s *Server) handlePairDeliver(w http.ResponseWriter, r *http.Request) {
	rid := chi.URLParam(r, "rid")
	if !pairRID.MatchString(rid) {
		writeErr(w, http.StatusNotFound, "not_found", "no such pairing request")
		return
	}
	var req struct {
		Resp string `json:"resp"`
	}
	if !decode(w, r, &req) {
		return
	}
	blob, err := auth.DecodeB64(req.Resp)
	if err != nil || len(blob) == 0 || len(blob) > maxPairRespBytes {
		writeErr(w, http.StatusBadRequest, "bad_pair_resp", "resp must be base64url, 1..4096 bytes")
		return
	}
	switch err := s.Store.DeliverPair(r.Context(), rid, blob); {
	case errors.Is(err, store.ErrNotFound):
		writeErr(w, http.StatusNotFound, "not_found", "no such pairing request")
	case errors.Is(err, store.ErrConflict):
		writeErr(w, http.StatusConflict, "pair_delivered", "pairing request already answered")
	case err != nil:
		s.internal(w, r, err)
	default:
		w.WriteHeader(http.StatusNoContent)
	}
}
