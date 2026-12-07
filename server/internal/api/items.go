package api

import (
	"bytes"
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"hash/fnv"
	"io"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"

	"github.com/assassins377/selfbox/server/internal/auth"
	"github.com/assassins377/selfbox/server/internal/blob"
	"github.com/assassins377/selfbox/server/internal/notify"
	"github.com/assassins377/selfbox/server/internal/store"
)

var (
	reUUID  = regexp.MustCompile(`^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$`)
	reHex32 = regexp.MustCompile(`^[0-9a-f]{32}$`)
	reSHA   = regexp.MustCompile(`^[0-9a-f]{64}$`)
)

const maxChunkCount = 1 << 20

func validItemID(s string) bool { return reUUID.MatchString(s) || reHex32.MatchString(s) }

type itemJSON struct {
	ItemID      string `json:"item_id"`
	Sender      string `json:"sender"`
	Recipients  any    `json:"recipients"`
	ChunkSize   int64  `json:"chunk_size"`
	ChunkCount  int    `json:"chunk_count"`
	CipherSize  int64  `json:"cipher_size"`
	Meta        string `json:"meta,omitempty"`
	Inline      string `json:"inline,omitempty"`
	TTL         int64  `json:"ttl_s"`
	State       string `json:"state"`
	Seq         *int64 `json:"seq,omitempty"`
	CreatedAt   int64  `json:"created_at"`
	CommittedAt *int64 `json:"committed_at,omitempty"`
	ExpiresAt   *int64 `json:"expires_at,omitempty"`
	DeletedAt   *int64 `json:"deleted_at,omitempty"`
	Acked       *bool  `json:"acked,omitempty"`
}

func toJSON(it *store.Item) itemJSON {
	j := itemJSON{ItemID: it.ID, Sender: it.SenderID, ChunkSize: it.ChunkSize, ChunkCount: it.ChunkCount,
		CipherSize: it.CipherSize, TTL: it.TTL, State: it.State, Seq: it.Seq, CreatedAt: it.CreatedAt,
		CommittedAt: it.CommittedAt, ExpiresAt: it.ExpiresAt, DeletedAt: it.DeletedAt}
	if it.RecipientsAll() {
		j.Recipients = "all"
	} else {
		j.Recipients = it.Recipients
	}
	if len(it.Meta) > 0 {
		j.Meta = auth.EncodeB64(it.Meta)
	}
	if len(it.Inline) > 0 {
		j.Inline = auth.EncodeB64(it.Inline)
	}
	return j
}

type createItemReq struct {
	ItemID     string          `json:"item_id"`
	Recipients json.RawMessage `json:"recipients"`
	ChunkSize  int64           `json:"chunk_size"`
	ChunkCount int             `json:"chunk_count"`
	CipherSize int64           `json:"cipher_size"`
	Meta       string          `json:"meta"`
	Inline     string          `json:"inline"`
	TTL        int64           `json:"ttl_s"`
}

// bodyHash is a canonical digest of the fields that define an item (idempotency).
func bodyHash(recips []string, req *createItemReq, meta, inline []byte) string {
	h := sha256.New()
	wr := func(b []byte) {
		var l [8]byte
		binary.BigEndian.PutUint64(l[:], uint64(len(b)))
		h.Write(l[:])
		h.Write(b)
	}
	if recips == nil {
		wr([]byte("all"))
	} else {
		wr([]byte(strings.Join(recips, ",")))
	}
	wr([]byte(strconv.FormatInt(req.ChunkSize, 10) + "/" + strconv.Itoa(req.ChunkCount) + "/" + strconv.FormatInt(req.CipherSize, 10) + "/" + strconv.FormatInt(req.TTL, 10)))
	wr(meta)
	wr(inline)
	return hex.EncodeToString(h.Sum(nil))
}

func (s *Server) handleCreateItem(w http.ResponseWriter, r *http.Request) {
	p := principal(r)
	var req createItemReq
	if !decode(w, r, &req) {
		return
	}
	bad := func(code, msg string) { writeErr(w, http.StatusBadRequest, code, msg) }
	req.ItemID = strings.ToLower(req.ItemID)
	if !validItemID(req.ItemID) {
		bad("bad_item_id", "item_id must be a UUID or 32 hex chars")
		return
	}
	var recips []string
	var all string
	trimmed := bytes.TrimSpace(req.Recipients)
	// Omitted or blank recipients is not "all". The spec requires the string
	// "all" or a non-empty device-id list.
	if len(trimmed) == 0 {
		bad("bad_recipients", `recipients must be "all" or a non-empty list of device ids`)
		return
	}
	if json.Unmarshal(trimmed, &all) == nil {
		if all != "all" {
			bad("bad_recipients", `recipients must be "all" or a list of device ids`)
			return
		}
	} else if err := json.Unmarshal(trimmed, &recips); err != nil || len(recips) == 0 {
		bad("bad_recipients", `recipients must be "all" or a non-empty list of device ids`)
		return
	} else {
		for _, d := range recips {
			if !auth.ValidID32(d) {
				bad("bad_recipients", "invalid device id in recipients")
				return
			}
		}
	}
	if req.CipherSize < 0 || req.ChunkCount < 0 || req.ChunkCount > maxChunkCount || req.TTL < 0 {
		bad("bad_sizes", "negative or too many values")
		return
	}
	if req.CipherSize > s.Cfg.MaxItemBytes {
		writeErr(w, http.StatusRequestEntityTooLarge, "item_too_large", "cipher_size exceeds MAX_ITEM_BYTES")
		return
	}
	if req.ChunkCount == 0 {
		if req.CipherSize != 0 {
			bad("bad_sizes", "chunk_count=0 requires cipher_size=0")
			return
		}
	} else {
		if req.ChunkSize <= 0 || req.ChunkSize > s.Cfg.MaxChunkBytes {
			writeErr(w, http.StatusRequestEntityTooLarge, "chunk_too_large", "chunk_size must be 1..MAX_CHUNK_BYTES")
			return
		}
		cnt := int64(req.ChunkCount)
		if req.CipherSize > cnt*req.ChunkSize || req.CipherSize <= (cnt-1)*req.ChunkSize {
			bad("bad_sizes", "cipher_size inconsistent with chunk_size*chunk_count")
			return
		}
	}
	meta, err := auth.DecodeB64(req.Meta)
	if err != nil || len(meta) == 0 {
		bad("bad_meta", "meta is required (base64url AEAD blob)")
		return
	}
	if int64(len(meta)) > s.Cfg.MaxMetaBytes {
		writeErr(w, http.StatusRequestEntityTooLarge, "meta_too_large", "meta exceeds limit")
		return
	}
	var inline []byte
	if req.Inline != "" {
		if inline, err = auth.DecodeB64(req.Inline); err != nil {
			bad("bad_inline", "inline must be base64url")
			return
		}
		if int64(len(inline)) > s.Cfg.MaxInlineBytes {
			writeErr(w, http.StatusRequestEntityTooLarge, "inline_too_large", "inline exceeds 4 KiB")
			return
		}
	}
	ttl := req.TTL
	if ttl == 0 {
		ttl = int64(s.Cfg.DefaultTTL / time.Second)
	}
	if max := int64(s.Cfg.MaxTTL / time.Second); ttl > max {
		ttl = max
	}
	it := &store.Item{ID: req.ItemID, SpaceID: p.SpaceID, SenderID: p.DeviceID, Recipients: recips,
		ChunkSize: req.ChunkSize, ChunkCount: req.ChunkCount, CipherSize: req.CipherSize, Meta: meta, Inline: inline,
		TTL: ttl, Charged: req.CipherSize + int64(len(meta)+len(inline)), BodyHash: bodyHash(recips, &req, meta, inline)}
	out, created, err := s.Store.CreateItem(r.Context(), it, s.Cfg.SpaceQuotaBytes)
	switch {
	case errors.Is(err, store.ErrConflict):
		writeErr(w, http.StatusConflict, "item_exists", "item_id already used with a different body")
		return
	case errors.Is(err, store.ErrInvalid):
		bad("unknown_recipient", "recipient is not an active device of this space")
		return
	case errors.Is(err, store.ErrQuota):
		writeErr(w, http.StatusInsufficientStorage, "quota_exceeded", "space quota exceeded")
		return
	case err != nil:
		s.internal(w, r, err)
		return
	}
	if created {
		writeJSON(w, http.StatusCreated, map[string]any{"item_id": out.ID, "state": out.State})
		return
	}
	present, err := s.present(r, out.ID)
	if err != nil {
		s.internal(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"item_id": out.ID, "state": out.State, "seq": out.Seq, "chunks_present": present})
}

func (s *Server) present(r *http.Request, id string) ([]int, error) {
	chunks, err := s.Store.ListChunks(r.Context(), id)
	if err != nil {
		return nil, err
	}
	present := make([]int, 0, len(chunks))
	for _, c := range chunks {
		present = append(present, c.N)
	}
	return present, nil
}

// loadVisible loads an item visible to the caller or writes 404.
func (s *Server) loadVisible(w http.ResponseWriter, r *http.Request) (*store.Item, bool) {
	id := strings.ToLower(chi.URLParam(r, "item_id"))
	if !validItemID(id) {
		writeErr(w, http.StatusNotFound, "not_found", "no such item")
		return nil, false
	}
	it, err := s.Store.GetItem(r.Context(), id)
	if errors.Is(err, store.ErrNotFound) || (err == nil && !it.CanSee(principal(r))) {
		writeErr(w, http.StatusNotFound, "not_found", "no such item")
		return nil, false
	} else if err != nil {
		s.internal(w, r, err)
		return nil, false
	}
	// Recipients only see committed items.
	if it.SenderID != principal(r).DeviceID && it.State == store.StateUploading {
		writeErr(w, http.StatusNotFound, "not_found", "no such item")
		return nil, false
	}
	return it, true
}

func (s *Server) handleGetItem(w http.ResponseWriter, r *http.Request) {
	it, ok := s.loadVisible(w, r)
	if !ok {
		return
	}
	j := toJSON(it)
	present, err := s.present(r, it.ID)
	if err != nil {
		s.internal(w, r, err)
		return
	}
	// Always emit chunks_present (even empty) for resume logic.
	type withPresent struct {
		itemJSON
		ChunksPresent []int `json:"chunks_present"`
	}
	writeJSON(w, http.StatusOK, withPresent{itemJSON: j, ChunksPresent: present})
}

func (s *Server) chunkLock(item string, n int) func() {
	h := fnv.New32a()
	h.Write([]byte(item))
	h.Write([]byte{byte(n), byte(n >> 8), byte(n >> 16), byte(n >> 24)})
	m := &s.locks[h.Sum32()%uint32(len(s.locks))]
	m.Lock()
	return m.Unlock
}

func parseN(w http.ResponseWriter, r *http.Request, it *store.Item) (int, bool) {
	n, err := strconv.Atoi(chi.URLParam(r, "n"))
	if err != nil || n < 0 || n >= it.ChunkCount {
		writeErr(w, http.StatusBadRequest, "bad_chunk_index", "chunk index out of range")
		return 0, false
	}
	return n, true
}

func (s *Server) handlePutChunk(w http.ResponseWriter, r *http.Request) {
	p := principal(r)
	it, ok := s.loadVisible(w, r)
	if !ok {
		return
	}
	if it.SenderID != p.DeviceID {
		writeErr(w, http.StatusForbidden, "not_sender", "only the sender uploads chunks")
		return
	}
	if it.State == store.StateDeleted {
		writeErr(w, http.StatusGone, "item_deleted", "item was deleted")
		return
	}
	n, ok := parseN(w, r, it)
	if !ok {
		return
	}
	want := strings.ToLower(r.Header.Get("X-Chunk-Sha256"))
	if !reSHA.MatchString(want) {
		writeErr(w, http.StatusBadRequest, "bad_chunk_sha256", "X-Chunk-Sha256 must be 64 hex chars")
		return
	}
	size := it.ExpectedChunkSize(n)
	if r.ContentLength >= 0 && r.ContentLength != size {
		// Unread body would stall HTTP/1.1 keep-alive; do not drain a lie.
		w.Header().Set("Connection", "close")
		writeErr(w, http.StatusBadRequest, "bad_chunk_size", "Content-Length must equal the expected chunk size "+strconv.FormatInt(size, 10))
		return
	}
	// Blobs.Write reads size+1 to reject oversize; MaxBytesReader closes the
	// connection if the client keeps sending after that.
	r.Body = http.MaxBytesReader(w, r.Body, size)
	unlock := s.chunkLock(it.ID, n)
	defer unlock()
	existing, err := s.Store.GetChunk(r.Context(), it.ID, n)
	if err == nil {
		if existing.SHA256 == want {
			if _, err := io.Copy(io.Discard, r.Body); err != nil {
				var mbe *http.MaxBytesError
				if errors.As(err, &mbe) {
					writeErr(w, http.StatusRequestEntityTooLarge, "too_large", "body too large")
					return
				}
			}
			writeJSON(w, http.StatusOK, map[string]any{"n": n, "status": "exists"})
		} else {
			w.Header().Set("Connection", "close")
			writeErr(w, http.StatusConflict, "chunk_conflict", "chunk already stored with a different hash")
		}
		return
	} else if !errors.Is(err, store.ErrNotFound) {
		s.internal(w, r, err)
		return
	}
	if it.State != store.StateUploading {
		w.Header().Set("Connection", "close")
		writeErr(w, http.StatusConflict, "item_committed", "item already committed")
		return
	}
	err = s.Blobs.Write(it.SpaceID, it.ID, n, r.Body, size, want)
	switch {
	case errors.Is(err, blob.ErrSize):
		writeErr(w, http.StatusBadRequest, "bad_chunk_size", "body length differs from expected chunk size")
		return
	case errors.Is(err, blob.ErrHash):
		writeErr(w, http.StatusUnprocessableEntity, "chunk_hash_mismatch", "SHA-256 of body does not match X-Chunk-Sha256")
		return
	case err != nil:
		var mbe *http.MaxBytesError
		if errors.As(err, &mbe) {
			writeErr(w, http.StatusRequestEntityTooLarge, "too_large", "body too large")
			return
		}
		// Client hang-ups during upload are normal on bad networks.
		s.Log.Warn().Err(err).Msg("chunk upload aborted")
		writeErr(w, http.StatusBadRequest, "upload_aborted", "failed to read body")
		return
	}
	if err := s.Store.PutChunk(r.Context(), it.ID, store.Chunk{N: n, Size: size, SHA256: want}); err != nil {
		s.internal(w, r, err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"n": n, "status": "stored"})
}

func (s *Server) handleGetChunk(w http.ResponseWriter, r *http.Request) {
	it, ok := s.loadVisible(w, r)
	if !ok {
		return
	}
	if it.State == store.StateDeleted {
		writeErr(w, http.StatusGone, "item_deleted", "item was deleted")
		return
	}
	if it.State != store.StateCommitted && it.SenderID != principal(r).DeviceID {
		writeErr(w, http.StatusNotFound, "not_found", "no such item")
		return
	}
	n, ok := parseN(w, r, it)
	if !ok {
		return
	}
	c, err := s.Store.GetChunk(r.Context(), it.ID, n)
	if errors.Is(err, store.ErrNotFound) {
		writeErr(w, http.StatusNotFound, "chunk_not_found", "chunk not uploaded")
		return
	} else if err != nil {
		s.internal(w, r, err)
		return
	}
	f, err := s.Blobs.Open(it.SpaceID, it.ID, n)
	if err != nil {
		s.internal(w, r, err)
		return
	}
	defer f.Close()
	w.Header().Set("Content-Type", "application/octet-stream")
	w.Header().Set("ETag", `"`+c.SHA256+`"`)
	w.Header().Set("X-Chunk-Sha256", c.SHA256)
	w.Header().Set("Cache-Control", "private, max-age=0")
	http.ServeContent(w, r, "", time.Time{}, f)
}

func (s *Server) handleCommit(w http.ResponseWriter, r *http.Request) {
	p := principal(r)
	id := strings.ToLower(chi.URLParam(r, "item_id"))
	res, err := s.Store.Commit(r.Context(), p, id)
	switch {
	case errors.Is(err, store.ErrNotFound):
		writeErr(w, http.StatusNotFound, "not_found", "no such item")
	case errors.Is(err, store.ErrGone):
		writeErr(w, http.StatusGone, "item_deleted", "item was deleted")
	case errors.Is(err, store.ErrConflict):
		writeJSON(w, http.StatusConflict, map[string]any{"error": "chunks_missing", "message": "not all chunks uploaded", "missing": res.Missing})
	case err != nil:
		s.internal(w, r, err)
	default:
		if !res.Already {
			s.Hub.Publish(p.SpaceID, notify.Event{T: "new", Seq: res.Seq})
		}
		writeJSON(w, http.StatusOK, map[string]any{"seq": res.Seq})
	}
}

func (s *Server) handleAck(w http.ResponseWriter, r *http.Request) {
	id := strings.ToLower(chi.URLParam(r, "item_id"))
	err := s.Store.Ack(r.Context(), principal(r), id)
	switch {
	case errors.Is(err, store.ErrNotFound):
		writeErr(w, http.StatusNotFound, "not_found", "no pending delivery for this device")
	case err != nil:
		s.internal(w, r, err)
	default:
		w.WriteHeader(http.StatusNoContent)
	}
}

func (s *Server) handleDeleteItem(w http.ResponseWriter, r *http.Request) {
	p := principal(r)
	id := strings.ToLower(chi.URLParam(r, "item_id"))
	it, err := s.Store.DeleteItem(r.Context(), p, id)
	switch {
	case errors.Is(err, store.ErrNotFound):
		writeErr(w, http.StatusNotFound, "not_found", "no such item")
		return
	case err != nil:
		s.internal(w, r, err)
		return
	}
	_ = s.Blobs.RemoveItem(it.SpaceID, it.ID)
	if it.Seq != nil {
		s.Hub.Publish(p.SpaceID, notify.Event{T: "deleted", ItemID: it.ID})
	}
	w.WriteHeader(http.StatusNoContent)
}
