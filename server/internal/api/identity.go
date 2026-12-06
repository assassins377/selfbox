package api

import (
	"errors"
	"net/http"
	"time"

	"github.com/go-chi/chi/v5"

	"github.com/assassins377/selfbox/server/internal/auth"
	"github.com/assassins377/selfbox/server/internal/notify"
	"github.com/assassins377/selfbox/server/internal/store"
)

const maxProfileBytes = 4 << 10

func (s *Server) handleChallenge(w http.ResponseWriter, r *http.Request) {
	var req struct {
		DeviceID string `json:"device_id"`
	}
	if !decode(w, r, &req) {
		return
	}
	if !auth.ValidID32(req.DeviceID) {
		writeErr(w, http.StatusBadRequest, "bad_device_id", "device_id must be 32 lowercase hex chars")
		return
	}
	nonce, err := s.Store.CreateChallenge(r.Context(), req.DeviceID, s.Cfg.ChallengeTTL)
	if err != nil {
		s.internal(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"nonce": nonce, "expires_in": int(s.Cfg.ChallengeTTL / time.Second)})
}

func (s *Server) handleToken(w http.ResponseWriter, r *http.Request) {
	var req struct {
		DeviceID string `json:"device_id"`
		Nonce    string `json:"nonce"`
		Sig      string `json:"sig"`
	}
	if !decode(w, r, &req) {
		return
	}
	tok, err := s.Store.IssueToken(r.Context(), req.DeviceID, req.Nonce, req.Sig, s.Cfg.TokenTTL)
	switch {
	case errors.Is(err, store.ErrRevoked):
		writeErr(w, http.StatusForbidden, "device_revoked", "device has been revoked")
	case errors.Is(err, store.ErrForbidden):
		writeErr(w, http.StatusUnauthorized, "bad_signature", "unknown/expired challenge or bad signature")
	case err != nil:
		s.internal(w, r, err)
	default:
		writeJSON(w, http.StatusOK, map[string]any{"token": tok, "expires_in": int(s.Cfg.TokenTTL / time.Second)})
	}
}

type registerReq struct {
	SpaceID    string `json:"space_id"`
	DevicePK   string `json:"device_pk"`
	EncProfile string `json:"enc_profile"`
}

func (s *Server) parseRegister(w http.ResponseWriter, req registerReq) (pk, prof []byte, ok bool) {
	if !auth.ValidID32(req.SpaceID) {
		writeErr(w, http.StatusBadRequest, "bad_space_id", "space_id must be 32 lowercase hex chars")
		return nil, nil, false
	}
	key, err := auth.ParsePK(req.DevicePK)
	if err != nil {
		writeErr(w, http.StatusBadRequest, "bad_device_pk", "device_pk must be a base64url Ed25519 public key")
		return nil, nil, false
	}
	if req.EncProfile != "" {
		prof, err = auth.DecodeB64(req.EncProfile)
		if err != nil || len(prof) > maxProfileBytes {
			writeErr(w, http.StatusBadRequest, "bad_enc_profile", "enc_profile must be base64url, <= 4 KiB")
			return nil, nil, false
		}
	}
	return key, prof, true
}

func (s *Server) handleCreateSpace(w http.ResponseWriter, r *http.Request) {
	var req struct {
		BootstrapToken string `json:"bootstrap_token"`
		registerReq
	}
	if !decode(w, r, &req) {
		return
	}
	pk, prof, ok := s.parseRegister(w, req.registerReq)
	if !ok {
		return
	}
	devID, err := s.Store.CreateSpace(r.Context(), req.BootstrapToken, req.SpaceID, pk, prof)
	switch {
	case errors.Is(err, store.ErrForbidden):
		writeErr(w, http.StatusForbidden, "bad_bootstrap_token", "unknown or expired bootstrap token")
	case errors.Is(err, store.ErrGone):
		writeErr(w, http.StatusGone, "bootstrap_token_used", "bootstrap token already used")
	case errors.Is(err, store.ErrConflict):
		writeErr(w, http.StatusConflict, "exists", "space or device already exists")
	case err != nil:
		s.internal(w, r, err)
	default:
		writeJSON(w, http.StatusCreated, map[string]any{"space_id": req.SpaceID, "device_id": devID})
	}
}

func (s *Server) handleInvite(w http.ResponseWriter, r *http.Request) {
	tok, err := s.Store.CreateInvite(r.Context(), principal(r), s.Cfg.InviteTTL)
	if err != nil {
		s.internal(w, r, err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"invite_token": tok, "expires_in": int(s.Cfg.InviteTTL / time.Second)})
}

func (s *Server) handleJoin(w http.ResponseWriter, r *http.Request) {
	var req struct {
		InviteToken string `json:"invite_token"`
		registerReq
	}
	if !decode(w, r, &req) {
		return
	}
	pk, prof, ok := s.parseRegister(w, req.registerReq)
	if !ok {
		return
	}
	devID, err := s.Store.JoinDevice(r.Context(), req.SpaceID, req.InviteToken, pk, prof)
	switch {
	case errors.Is(err, store.ErrForbidden):
		writeErr(w, http.StatusForbidden, "bad_invite", "unknown or expired invite")
	case errors.Is(err, store.ErrGone):
		writeErr(w, http.StatusGone, "invite_used", "invite already used")
	case errors.Is(err, store.ErrConflict):
		writeErr(w, http.StatusConflict, "device_exists", "device already registered")
	case err != nil:
		s.internal(w, r, err)
	default:
		s.Hub.Publish(req.SpaceID, notify.Event{T: "device", DeviceID: devID, Action: "joined"})
		writeJSON(w, http.StatusCreated, map[string]any{"device_id": devID})
	}
}

type deviceJSON struct {
	DeviceID   string `json:"device_id"`
	PK         string `json:"pk"`
	EncProfile string `json:"enc_profile,omitempty"`
	CreatedAt  int64  `json:"created_at"`
	LastSeen   int64  `json:"last_seen"`
	Revoked    bool   `json:"revoked"`
	RevokedAt  *int64 `json:"revoked_at,omitempty"`
}

func (s *Server) handleListDevices(w http.ResponseWriter, r *http.Request) {
	devs, err := s.Store.ListDevices(r.Context(), principal(r).SpaceID)
	if err != nil {
		s.internal(w, r, err)
		return
	}
	out := make([]deviceJSON, 0, len(devs))
	for _, d := range devs {
		dj := deviceJSON{DeviceID: d.ID, PK: auth.EncodeB64(d.PK), CreatedAt: d.CreatedAt, LastSeen: d.LastSeen,
			Revoked: d.RevokedAt != nil, RevokedAt: d.RevokedAt}
		if len(d.EncProfile) > 0 {
			dj.EncProfile = auth.EncodeB64(d.EncProfile)
		}
		out = append(out, dj)
	}
	writeJSON(w, http.StatusOK, map[string]any{"devices": out})
}

func (s *Server) handleRevoke(w http.ResponseWriter, r *http.Request) {
	p := principal(r)
	id := chi.URLParam(r, "device_id")
	err := s.Store.RevokeDevice(r.Context(), p, id)
	switch {
	case errors.Is(err, store.ErrNotFound):
		writeErr(w, http.StatusNotFound, "not_found", "no such active device in this space")
	case err != nil:
		s.internal(w, r, err)
	default:
		s.Hub.Kick(p.SpaceID, id)
		s.Hub.Publish(p.SpaceID, notify.Event{T: "device", DeviceID: id, Action: "revoked"})
		w.WriteHeader(http.StatusNoContent)
	}
}
