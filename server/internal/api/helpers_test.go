package api_test

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/rs/zerolog"

	"github.com/assassins377/selfbox/server/internal/api"
	"github.com/assassins377/selfbox/server/internal/auth"
	"github.com/assassins377/selfbox/server/internal/blob"
	"github.com/assassins377/selfbox/server/internal/config"
	"github.com/assassins377/selfbox/server/internal/janitor"
	"github.com/assassins377/selfbox/server/internal/notify"
	"github.com/assassins377/selfbox/server/internal/store"
)

// syncBuf is a goroutine-safe log sink.
type syncBuf struct {
	mu sync.Mutex
	b  bytes.Buffer
}

func (s *syncBuf) Write(p []byte) (int, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.b.Write(p)
}

func (s *syncBuf) String() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.b.String()
}

type env struct {
	t       *testing.T
	cfg     config.Config
	st      *store.Store
	blobs   *blob.Store
	jan     *janitor.Janitor
	srv     *httptest.Server
	base    string
	logs    *syncBuf
	offset  atomic.Int64 // fake clock offset, seconds
	dataDir string
}

func newEnv(t *testing.T, mut func(*config.Config)) *env {
	t.Helper()
	cfg := config.Default()
	cfg.DataDir = t.TempDir()
	cfg.RateAuthPerMin = 1000
	cfg.RatePairCreate = 1000
	cfg.RatePairPoll = 1000
	cfg.WSPing = 200 * time.Millisecond
	if mut != nil {
		mut(&cfg)
	}
	e := &env{t: t, cfg: cfg, logs: &syncBuf{}, dataDir: cfg.DataDir}
	st, err := store.Open(context.Background(), cfg.DataDir)
	if err != nil {
		t.Fatal(err)
	}
	st.Now = func() time.Time { return time.Now().Add(time.Duration(e.offset.Load()) * time.Second) }
	bl, err := blob.New(cfg.DataDir)
	if err != nil {
		t.Fatal(err)
	}
	log := zerolog.New(e.logs)
	e.st, e.blobs = st, bl
	e.jan = &janitor.Janitor{Store: st, Blobs: bl, UploadStale: cfg.UploadStale, AckGrace: cfg.AckGrace, Log: log}
	e.srv = httptest.NewServer(api.New(cfg, st, bl, notify.NewHub(), log).Handler())
	e.base = e.srv.URL + cfg.PathPrefix
	t.Cleanup(func() { e.srv.Close(); st.Close() })
	return e
}

func (e *env) advance(d time.Duration) { e.offset.Add(int64(d / time.Second)) }

type device struct {
	pk    ed25519.PublicKey
	sk    ed25519.PrivateKey
	id    string
	token string
}

func newDevice() *device {
	pk, sk, _ := ed25519.GenerateKey(rand.Reader)
	return &device{pk: pk, sk: sk, id: auth.DeviceID(pk)}
}

type resp struct {
	code int
	body []byte
	hdr  http.Header
}

func (r resp) json(t *testing.T) map[string]any {
	t.Helper()
	var m map[string]any
	if err := json.Unmarshal(r.body, &m); err != nil {
		t.Fatalf("bad json %q: %v", r.body, err)
	}
	return m
}

func (e *env) do(method, path, token string, body any, hdr map[string]string) resp {
	e.t.Helper()
	var rd io.Reader
	switch b := body.(type) {
	case nil:
	case []byte:
		rd = bytes.NewReader(b)
	default:
		j, _ := json.Marshal(b)
		rd = bytes.NewReader(j)
	}
	req, err := http.NewRequest(method, e.base+path, rd)
	if err != nil {
		e.t.Fatal(err)
	}
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	for k, v := range hdr {
		req.Header.Set(k, v)
	}
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		e.t.Fatal(err)
	}
	defer res.Body.Close()
	b, _ := io.ReadAll(res.Body)
	return resp{code: res.StatusCode, body: b, hdr: res.Header}
}

func (e *env) expect(r resp, code int) resp {
	e.t.Helper()
	if r.code != code {
		e.t.Fatalf("want HTTP %d, got %d: %s", code, r.code, r.body)
	}
	return r
}

func (e *env) login(d *device) {
	e.t.Helper()
	ch := e.expect(e.do("POST", "/auth/challenge", "", map[string]any{"device_id": d.id}, nil), 200).json(e.t)
	nonceB64 := ch["nonce"].(string)
	nonce, _ := auth.DecodeB64(nonceB64)
	sig := ed25519.Sign(d.sk, auth.AuthMessage(nonce, d.id))
	tok := e.expect(e.do("POST", "/auth/token", "", map[string]any{"device_id": d.id, "nonce": nonceB64, "sig": auth.EncodeB64(sig)}, nil), 200).json(e.t)
	d.token = tok["token"].(string)
}

func randomHex(n int) string {
	b := make([]byte, n)
	rand.Read(b)
	return hex.EncodeToString(b)
}

// setupSpace creates a space with `n` logged-in devices.
func (e *env) setupSpace(n int) (string, []*device) {
	e.t.Helper()
	boot, err := e.st.CreateBootstrap(context.Background(), e.cfg.BootstrapTTL)
	if err != nil {
		e.t.Fatal(err)
	}
	space := randomHex(16)
	first := newDevice()
	e.expect(e.do("POST", "/spaces", "", map[string]any{"bootstrap_token": boot, "space_id": space,
		"device_pk": auth.EncodeB64(first.pk), "enc_profile": auth.EncodeB64([]byte("opaque-profile"))}, nil), 201)
	e.login(first)
	devs := []*device{first}
	for i := 1; i < n; i++ {
		inv := e.expect(e.do("POST", "/invites", first.token, nil, nil), 201).json(e.t)["invite_token"].(string)
		d := newDevice()
		e.expect(e.do("POST", "/devices/join", "", map[string]any{"space_id": space, "invite_token": inv,
			"device_pk": auth.EncodeB64(d.pk)}, nil), 201)
		e.login(d)
		devs = append(devs, d)
	}
	return space, devs
}

// payload is a random "ciphertext" split into chunks.
type payload struct {
	id        string
	chunkSize int
	chunks    [][]byte
	size      int
}

func newPayload(size, chunkSize int) *payload {
	p := &payload{id: randomHex(16), chunkSize: chunkSize, size: size}
	data := make([]byte, size)
	rand.Read(data)
	for off := 0; off < size; off += chunkSize {
		end := min(off+chunkSize, size)
		p.chunks = append(p.chunks, data[off:end])
	}
	return p
}

func sha(b []byte) string { s := sha256.Sum256(b); return hex.EncodeToString(s[:]) }

func (p *payload) manifest(recipients any) map[string]any {
	return map[string]any{"item_id": p.id, "recipients": recipients, "chunk_size": p.chunkSize,
		"chunk_count": len(p.chunks), "cipher_size": p.size, "meta": auth.EncodeB64([]byte("encrypted-meta-" + p.id))}
}

func (e *env) putChunk(tok string, p *payload, n int) resp {
	return e.do("PUT", fmt.Sprintf("/items/%s/chunks/%d", p.id, n), tok, p.chunks[n], map[string]string{"X-Chunk-Sha256": sha(p.chunks[n])})
}

// send uploads and commits a payload, returning seq.
func (e *env) send(tok string, p *payload, recipients any) int64 {
	e.t.Helper()
	e.expect(e.do("POST", "/items", tok, p.manifest(recipients), nil), 201)
	for n := range p.chunks {
		e.expect(e.putChunk(tok, p, n), 201)
	}
	return int64(e.expect(e.do("POST", "/items/"+p.id+"/commit", tok, nil, nil), 200).json(e.t)["seq"].(float64))
}

func ed25519Sign(d *device, nonce []byte) string {
	return auth.EncodeB64(ed25519.Sign(d.sk, auth.AuthMessage(nonce, d.id)))
}
