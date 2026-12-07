package api_test

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"

	"github.com/assassins377/selfbox/server/internal/auth"
	"github.com/assassins377/selfbox/server/internal/config"
)

func TestHealthAndVersion(t *testing.T) {
	e := newEnv(t, nil)
	r, err := http.Get(e.srv.URL + "/healthz")
	if err != nil || r.StatusCode != 200 {
		t.Fatalf("healthz: %v %v", err, r)
	}
	v := e.expect(e.do("GET", "/version", "", nil, nil), 200).json(t)
	if v["proto"].(float64) != 1 {
		t.Fatalf("proto: %v", v)
	}
	// healthz is not under the public prefix
	e.expect(e.do("GET", "/healthz", "", nil, nil), 404)
}

func TestFullFlowTextAndFile(t *testing.T) {
	e := newEnv(t, nil)
	_, devs := e.setupSpace(2)
	a, b := devs[0], devs[1]

	// devices list
	list := e.expect(e.do("GET", "/devices", b.token, nil, nil), 200).json(t)
	if n := len(list["devices"].([]any)); n != 2 {
		t.Fatalf("devices: %d", n)
	}

	// inline-only text item (no chunks)
	text := map[string]any{"item_id": randomHex(16), "recipients": "all", "chunk_size": 0, "chunk_count": 0,
		"cipher_size": 0, "meta": auth.EncodeB64([]byte("m")), "inline": auth.EncodeB64([]byte("ciphertext-of-text"))}
	e.expect(e.do("POST", "/items", a.token, text, nil), 201)
	s1 := e.expect(e.do("POST", "/items/"+text["item_id"].(string)+"/commit", a.token, nil, nil), 200).json(t)["seq"].(float64)

	// 3.5 chunks file
	p := newPayload(3*4096+100, 4096)
	s2 := e.send(a.token, p, []string{b.id})
	if s1 != 1 || s2 != 2 {
		t.Fatalf("seq: %v %v", s1, s2)
	}

	feed := e.expect(e.do("GET", "/feed?after=0", b.token, nil, nil), 200).json(t)
	items := feed["items"].([]any)
	if len(items) != 2 || feed["next_seq"].(float64) != 2 {
		t.Fatalf("feed: %s", mustJSON(feed))
	}
	if items[0].(map[string]any)["inline"] != text["inline"] {
		t.Fatalf("inline mismatch")
	}
	// after cursor
	feed = e.expect(e.do("GET", "/feed?after=2", b.token, nil, nil), 200).json(t)
	if len(feed["items"].([]any)) != 0 || feed["next_seq"].(float64) != 2 {
		t.Fatalf("feed after: %s", mustJSON(feed))
	}
	// download + verify every chunk
	for n, want := range p.chunks {
		r := e.expect(e.do("GET", fmt.Sprintf("/items/%s/chunks/%d", p.id, n), b.token, nil, nil), 200)
		if !bytes.Equal(r.body, want) || r.hdr.Get("X-Chunk-Sha256") != sha(want) {
			t.Fatalf("chunk %d mismatch", n)
		}
	}
	// Range request
	r := e.expect(e.do("GET", "/items/"+p.id+"/chunks/0", b.token, nil, map[string]string{"Range": "bytes=10-19"}), 206)
	if !bytes.Equal(r.body, p.chunks[0][10:20]) {
		t.Fatal("range mismatch")
	}
	// ETag conditional
	e.expect(e.do("GET", "/items/"+p.id+"/chunks/0", b.token, nil, map[string]string{"If-None-Match": `"` + sha(p.chunks[0]) + `"`}), 304)

	// ack
	e.expect(e.do("POST", "/items/"+p.id+"/ack", b.token, nil, nil), 204)
	feed = e.expect(e.do("GET", "/feed?after=1", b.token, nil, nil), 200).json(t)
	if feed["items"].([]any)[0].(map[string]any)["acked"] != true {
		t.Fatalf("acked flag missing: %s", mustJSON(feed))
	}
	// sender cannot ack its own item
	e.expect(e.do("POST", "/items/"+p.id+"/ack", a.token, nil, nil), 404)
}

func TestIdempotentPutAndHashChecks(t *testing.T) {
	e := newEnv(t, nil)
	_, devs := e.setupSpace(2)
	a := devs[0]
	p := newPayload(2*1024+10, 1024)
	man := p.manifest("all")
	e.expect(e.do("POST", "/items", a.token, man, nil), 201)
	// same manifest again -> 200, same item
	r := e.expect(e.do("POST", "/items", a.token, man, nil), 200).json(t)
	if r["state"] != "uploading" {
		t.Fatalf("state: %v", r)
	}
	// different body for same id -> 409
	man2 := p.manifest("all")
	man2["ttl_s"] = 60
	e.expect(e.do("POST", "/items", a.token, man2, nil), 409)

	e.expect(e.putChunk(a.token, p, 0), 201)
	// identical PUT -> 200
	e.expect(e.putChunk(a.token, p, 0), 200)
	// different content, same index -> 409
	other := make([]byte, len(p.chunks[0]))
	e.expect(e.do("PUT", "/items/"+p.id+"/chunks/0", a.token, other, map[string]string{"X-Chunk-Sha256": sha(other)}), 409)
	// wrong hash header -> 422
	e.expect(e.do("PUT", "/items/"+p.id+"/chunks/1", a.token, p.chunks[1], map[string]string{"X-Chunk-Sha256": sha([]byte("x"))}), 422)
	// wrong size -> 400
	e.expect(e.do("PUT", "/items/"+p.id+"/chunks/1", a.token, p.chunks[1][:10], map[string]string{"X-Chunk-Sha256": sha(p.chunks[1][:10])}), 400)
	// advertised Content-Length != chunk size: 400 and drop the connection
	{
		req, _ := http.NewRequest("PUT", e.base+"/items/"+p.id+"/chunks/1", bytes.NewReader([]byte{1}))
		req.Header.Set("Authorization", "Bearer "+a.token)
		req.Header.Set("X-Chunk-Sha256", sha(p.chunks[1]))
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		res.Body.Close()
		if res.StatusCode != 400 {
			t.Fatalf("want 400, got %d", res.StatusCode)
		}
		if !res.Close {
			t.Fatal("expected Connection: close")
		}
	}
	// out of range
	e.expect(e.do("PUT", "/items/"+p.id+"/chunks/3", a.token, p.chunks[1], map[string]string{"X-Chunk-Sha256": sha(p.chunks[1])}), 400)
	// missing header
	e.expect(e.do("PUT", "/items/"+p.id+"/chunks/1", a.token, p.chunks[1], nil), 400)
	// recipient cannot upload / see uploading item
	e.expect(e.putChunk(devs[1].token, p, 1), 404)
	// no temp files left behind
	dir := filepath.Join(e.dataDir, "blobs")
	filepath.Walk(dir, func(path string, info os.FileInfo, err error) error {
		if err == nil && strings.HasSuffix(path, ".tmp") {
			t.Errorf("leftover temp file %s", path)
		}
		return nil
	})
}

func TestResumeAfterKilledUpload(t *testing.T) {
	e := newEnv(t, nil)
	_, devs := e.setupSpace(2)
	a, b := devs[0], devs[1]
	p := newPayload(5*2048, 2048)
	e.expect(e.do("POST", "/items", a.token, p.manifest("all"), nil), 201)
	e.expect(e.putChunk(a.token, p, 0), 201)
	e.expect(e.putChunk(a.token, p, 3), 201)

	// Simulate a connection killed mid-body for chunk 1: send half the bytes, then close.
	req, _ := http.NewRequest("PUT", e.base+"/items/"+p.id+"/chunks/1", &killReader{data: p.chunks[1][:1000]})
	req.ContentLength = int64(len(p.chunks[1]))
	req.Header.Set("Authorization", "Bearer "+a.token)
	req.Header.Set("X-Chunk-Sha256", sha(p.chunks[1]))
	if res, err := http.DefaultClient.Do(req); err == nil {
		res.Body.Close()
	}

	// commit is refused while chunks are missing
	r := e.expect(e.do("POST", "/items/"+p.id+"/commit", a.token, nil, nil), 409).json(t)
	if fmt.Sprint(r["missing"]) != "[1 2 4]" {
		t.Fatalf("missing: %v", r["missing"])
	}
	// recipient does not see it yet
	e.expect(e.do("GET", "/items/"+p.id, b.token, nil, nil), 404)

	// "new process": re-login, ask what is present
	e.login(a)
	st := e.expect(e.do("GET", "/items/"+p.id, a.token, nil, nil), 200).json(t)
	if fmt.Sprint(st["chunks_present"]) != "[0 3]" {
		t.Fatalf("chunks_present: %v", st["chunks_present"])
	}
	for _, n := range []int{1, 2, 4} {
		e.expect(e.putChunk(a.token, p, n), 201)
	}
	seq := e.expect(e.do("POST", "/items/"+p.id+"/commit", a.token, nil, nil), 200).json(t)["seq"]
	// commit is idempotent
	seq2 := e.expect(e.do("POST", "/items/"+p.id+"/commit", a.token, nil, nil), 200).json(t)["seq"]
	if seq != seq2 {
		t.Fatalf("commit not idempotent: %v %v", seq, seq2)
	}
	// re-uploading an existing chunk after commit is still 200
	e.expect(e.putChunk(a.token, p, 2), 200)
	for n, want := range p.chunks {
		got := e.expect(e.do("GET", fmt.Sprintf("/items/%s/chunks/%d", p.id, n), b.token, nil, nil), 200).body
		if !bytes.Equal(got, want) {
			t.Fatalf("chunk %d corrupt after resume", n)
		}
	}
}

// killReader yields some bytes and then fails, aborting the request body.
type killReader struct {
	data []byte
	done bool
}

func (k *killReader) Read(p []byte) (int, error) {
	if !k.done {
		k.done = true
		return copy(p, k.data), nil
	}
	return 0, fmt.Errorf("connection killed")
}

func TestAuthErrors(t *testing.T) {
	e := newEnv(t, nil)
	_, devs := e.setupSpace(2)
	_, other := e.setupSpace(1)
	a := devs[0]

	e.expect(e.do("GET", "/feed", "", nil, nil), 401)
	e.expect(e.do("GET", "/feed", "not-a-real-token", nil, nil), 401)
	e.expect(e.do("GET", "/feed", strings.ToUpper(a.token), nil, nil), 401)

	// bad signature
	ch := e.expect(e.do("POST", "/auth/challenge", "", map[string]any{"device_id": a.id}, nil), 200).json(t)
	e.expect(e.do("POST", "/auth/token", "", map[string]any{"device_id": a.id, "nonce": ch["nonce"], "sig": auth.EncodeB64(make([]byte, 64))}, nil), 401)
	// challenge is single-use even after a failed attempt
	e.expect(e.do("POST", "/auth/token", "", map[string]any{"device_id": a.id, "nonce": ch["nonce"], "sig": auth.EncodeB64(make([]byte, 64))}, nil), 401)
	// unknown device still gets a nonce (no enumeration) but no token
	unknown := newDevice()
	e.expect(e.do("POST", "/auth/challenge", "", map[string]any{"device_id": unknown.id}, nil), 200)

	// a device of another space cannot read our items
	p := newPayload(100, 100)
	e.send(a.token, p, "all")
	e.expect(e.do("GET", "/items/"+p.id, other[0].token, nil, nil), 404)
	e.expect(e.do("GET", "/items/"+p.id+"/chunks/0", other[0].token, nil, nil), 404)
	if n := len(e.expect(e.do("GET", "/feed", other[0].token, nil, nil), 200).json(t)["items"].([]any)); n != 0 {
		t.Fatal("foreign feed leak")
	}

	// expired token -> 401
	e.advance(e.cfg.TokenTTL + time.Minute)
	e.expect(e.do("GET", "/feed", a.token, nil, nil), 401)
	e.login(a)
	e.expect(e.do("GET", "/feed", a.token, nil, nil), 200)

	// revoke b -> b gets 403, cannot log in again
	b := devs[1]
	e.login(b)
	e.expect(e.do("DELETE", "/devices/"+b.id, a.token, nil, nil), 204)
	e.expect(e.do("GET", "/feed", b.token, nil, nil), 403)
	ch = e.expect(e.do("POST", "/auth/challenge", "", map[string]any{"device_id": b.id}, nil), 200).json(t)
	nonce, _ := auth.DecodeB64(ch["nonce"].(string))
	sig := ed25519Sign(b, nonce)
	e.expect(e.do("POST", "/auth/token", "", map[string]any{"device_id": b.id, "nonce": ch["nonce"], "sig": sig}, nil), 403)
	// cannot revoke a device of another space
	e.expect(e.do("DELETE", "/devices/"+other[0].id, a.token, nil, nil), 404)
}

func TestInviteReuseAndBootstrap(t *testing.T) {
	e := newEnv(t, nil)
	space, devs := e.setupSpace(1)
	a := devs[0]
	inv := e.expect(e.do("POST", "/invites", a.token, nil, nil), 201).json(t)["invite_token"].(string)
	d1, d2 := newDevice(), newDevice()
	e.expect(e.do("POST", "/devices/join", "", map[string]any{"space_id": space, "invite_token": inv, "device_pk": auth.EncodeB64(d1.pk)}, nil), 201)
	// reuse -> 410
	e.expect(e.do("POST", "/devices/join", "", map[string]any{"space_id": space, "invite_token": inv, "device_pk": auth.EncodeB64(d2.pk)}, nil), 410)
	// unknown -> 403
	e.expect(e.do("POST", "/devices/join", "", map[string]any{"space_id": space, "invite_token": "nope", "device_pk": auth.EncodeB64(d2.pk)}, nil), 403)
	// expired -> 403
	inv2 := e.expect(e.do("POST", "/invites", a.token, nil, nil), 201).json(t)["invite_token"].(string)
	e.advance(e.cfg.InviteTTL + time.Second)
	e.expect(e.do("POST", "/devices/join", "", map[string]any{"space_id": space, "invite_token": inv2, "device_pk": auth.EncodeB64(d2.pk)}, nil), 403)
	// invite for another space id -> 403
	e.login(a)
	inv3 := e.expect(e.do("POST", "/invites", a.token, nil, nil), 201).json(t)["invite_token"].(string)
	e.expect(e.do("POST", "/devices/join", "", map[string]any{"space_id": randomHex(16), "invite_token": inv3, "device_pk": auth.EncodeB64(d2.pk)}, nil), 403)

	// bootstrap token is one-time
	boot, _ := e.st.CreateBootstrap(context.Background(), e.cfg.BootstrapTTL)
	x := newDevice()
	e.expect(e.do("POST", "/spaces", "", map[string]any{"bootstrap_token": boot, "space_id": randomHex(16), "device_pk": auth.EncodeB64(x.pk)}, nil), 201)
	y := newDevice()
	e.expect(e.do("POST", "/spaces", "", map[string]any{"bootstrap_token": boot, "space_id": randomHex(16), "device_pk": auth.EncodeB64(y.pk)}, nil), 410)
	e.expect(e.do("POST", "/spaces", "", map[string]any{"bootstrap_token": "bogus", "space_id": randomHex(16), "device_pk": auth.EncodeB64(y.pk)}, nil), 403)
	// existing space id -> 409
	boot2, _ := e.st.CreateBootstrap(context.Background(), e.cfg.BootstrapTTL)
	e.expect(e.do("POST", "/spaces", "", map[string]any{"bootstrap_token": boot2, "space_id": space, "device_pk": auth.EncodeB64(y.pk)}, nil), 409)
	// malformed pk -> 400
	e.expect(e.do("POST", "/spaces", "", map[string]any{"bootstrap_token": boot2, "space_id": randomHex(16), "device_pk": "AAAA"}, nil), 400)
}

func TestQuotaAndLimits(t *testing.T) {
	e := newEnv(t, func(c *config.Config) {
		c.SpaceQuotaBytes = 10_000
		c.MaxItemBytes = 8_000
		c.MaxChunkBytes = 4096
	})
	_, devs := e.setupSpace(1)
	a := devs[0]
	big := newPayload(8_001, 4096)
	e.expect(e.do("POST", "/items", a.token, big.manifest("all"), nil), 413)
	tooBigChunk := newPayload(5000, 5000)
	e.expect(e.do("POST", "/items", a.token, tooBigChunk.manifest("all"), nil), 413)

	p1 := newPayload(6_000, 4096)
	e.send(a.token, p1, "all")
	p2 := newPayload(6_000, 4096)
	e.expect(e.do("POST", "/items", a.token, p2.manifest("all"), nil), 507)
	// deleting frees quota
	e.expect(e.do("DELETE", "/items/"+p1.id, a.token, nil, nil), 204)
	e.expect(e.do("POST", "/items", a.token, p2.manifest("all"), nil), 201)

	// inconsistent sizes
	bad := newPayload(100, 50)
	m := bad.manifest("all")
	m["chunk_count"] = 5
	e.expect(e.do("POST", "/items", a.token, m, nil), 400)
	// unknown recipient
	m = newPayload(10, 10).manifest([]string{randomHex(16)})
	e.expect(e.do("POST", "/items", a.token, m, nil), 400)
	// inline > 4 KiB
	m = map[string]any{"item_id": randomHex(16), "recipients": "all", "chunk_count": 0, "cipher_size": 0,
		"meta": auth.EncodeB64([]byte("m")), "inline": auth.EncodeB64(make([]byte, 4097))}
	e.expect(e.do("POST", "/items", a.token, m, nil), 413)

	// omitted, blank, and empty recipients are not "all"
	m = map[string]any{"item_id": randomHex(16), "chunk_count": 0, "cipher_size": 0,
		"meta": auth.EncodeB64([]byte("m"))}
	r := e.expect(e.do("POST", "/items", a.token, m, nil), 400)
	if !bytes.Contains(r.body, []byte(`"bad_recipients"`)) {
		t.Fatalf("omitted recipients: %s", r.body)
	}
	m["recipients"] = ""
	e.expect(e.do("POST", "/items", a.token, m, nil), 400)
	m["recipients"] = []any{}
	e.expect(e.do("POST", "/items", a.token, m, nil), 400)
	m["recipients"] = nil
	e.expect(e.do("POST", "/items", a.token, m, nil), 400)
}

func TestTTLAndJanitor(t *testing.T) {
	e := newEnv(t, func(c *config.Config) { c.AckGrace = time.Hour })
	_, devs := e.setupSpace(2)
	a, b := devs[0], devs[1]
	ctx := context.Background()

	short := newPayload(300, 100)
	m := short.manifest("all")
	m["ttl_s"] = 120
	e.expect(e.do("POST", "/items", a.token, m, nil), 201)
	for n := range short.chunks {
		e.expect(e.putChunk(a.token, short, n), 201)
	}
	e.expect(e.do("POST", "/items/"+short.id+"/commit", a.token, nil, nil), 200)

	acked := newPayload(200, 100)
	e.send(a.token, acked, "all")
	e.expect(e.do("POST", "/items/"+acked.id+"/ack", b.token, nil, nil), 204)

	stale := newPayload(200, 100)
	e.expect(e.do("POST", "/items", a.token, stale.manifest("all"), nil), 201)
	e.expect(e.putChunk(a.token, stale, 0), 201)

	keep := newPayload(200, 100)
	e.send(a.token, keep, "all")

	// orphan dir on disk
	orphan := filepath.Join(e.blobs.Root(), "deadbeefdeadbeefdeadbeefdeadbeef", randomHex(16))
	os.MkdirAll(orphan, 0o700)
	os.WriteFile(filepath.Join(orphan, "0.bin"), []byte("x"), 0o600)

	// nothing to do yet except the orphan
	rep, err := e.jan.RunOnce(ctx, true)
	if err != nil || rep.Total() != 1 || len(rep.Orphans) != 1 {
		t.Fatalf("dry run 1: %+v %v", rep, err)
	}

	// +2h: short TTL expired, acked item beyond grace
	e.advance(2 * time.Hour)
	rep, _ = e.jan.RunOnce(ctx, true)
	if len(rep.Expired) != 1 || len(rep.FullyAcked) != 1 || len(rep.StaleUploads) != 0 {
		t.Fatalf("dry run 2: %+v", rep)
	}
	// dry-run changed nothing
	e.login(b)
	e.expect(e.do("GET", "/items/"+short.id+"/chunks/0", b.token, nil, nil), 200)

	// +25h: stale upload too
	e.advance(23 * time.Hour)
	rep, err = e.jan.RunOnce(ctx, false)
	if err != nil || len(rep.Expired) != 1 || len(rep.FullyAcked) != 1 || len(rep.StaleUploads) != 1 || len(rep.Orphans) != 1 {
		t.Fatalf("real run: %+v %v", rep, err)
	}
	e.login(a)
	e.login(b)
	for _, id := range []string{short.id, acked.id, stale.id} {
		e.expect(e.do("GET", "/items/"+id, a.token, nil, nil), 404)
		if _, err := os.Stat(filepath.Join(e.blobs.Root(), "x", id)); err == nil {
			t.Fatalf("blob dir of %s still present", id)
		}
	}
	if _, err := os.Stat(orphan); !os.IsNotExist(err) {
		t.Fatal("orphan not removed")
	}
	e.expect(e.do("GET", "/items/"+keep.id+"/chunks/1", b.token, nil, nil), 200)
	// quota fully released for removed items
	st, _ := e.st.GetStats(ctx)
	wantUsed := int64(keep.size + len("encrypted-meta-"+keep.id))
	if st.UsedBytes != wantUsed {
		t.Fatalf("used_bytes=%d want %d", st.UsedBytes, wantUsed)
	}
	// default TTL (7d) applies to keep
	e.advance(7*24*time.Hour + time.Minute)
	rep, _ = e.jan.RunOnce(ctx, false)
	if len(rep.Expired) != 1 {
		t.Fatalf("default ttl: %+v", rep)
	}
}

func TestDeleteForAllTombstone(t *testing.T) {
	e := newEnv(t, nil)
	_, devs := e.setupSpace(2)
	a, b := devs[0], devs[1]
	p := newPayload(100, 100)
	e.send(a.token, p, "all")
	e.expect(e.do("DELETE", "/items/"+p.id, b.token, nil, nil), 204)
	e.expect(e.do("GET", "/items/"+p.id+"/chunks/0", b.token, nil, nil), 410)
	feed := e.expect(e.do("GET", "/feed?after=0", a.token, nil, nil), 200).json(t)
	it := feed["items"].([]any)[0].(map[string]any)
	if it["state"] != "deleted" || it["meta"] != nil {
		t.Fatalf("tombstone: %v", it)
	}
	// second delete is fine
	e.expect(e.do("DELETE", "/items/"+p.id, a.token, nil, nil), 204)
}

func TestLongPoll(t *testing.T) {
	e := newEnv(t, nil)
	_, devs := e.setupSpace(2)
	a, b := devs[0], devs[1]
	done := make(chan resp, 1)
	start := time.Now()
	go func() { done <- e.do("GET", "/feed?after=0&wait=10", b.token, nil, nil) }()
	time.Sleep(300 * time.Millisecond)
	p := newPayload(10, 10)
	e.send(a.token, p, []string{b.id})
	select {
	case r := <-done:
		if r.code != 200 || !strings.Contains(string(r.body), p.id) {
			t.Fatalf("long-poll: %d %s", r.code, r.body)
		}
		if time.Since(start) > 5*time.Second {
			t.Fatal("long-poll did not wake up early")
		}
	case <-time.After(8 * time.Second):
		t.Fatal("long-poll timeout")
	}
	// times out with empty list
	r := e.expect(e.do("GET", "/feed?after=1&wait=1", b.token, nil, nil), 200).json(t)
	if len(r["items"].([]any)) != 0 {
		t.Fatal("expected empty")
	}
}

func TestWebSocketEvents(t *testing.T) {
	e := newEnv(t, func(c *config.Config) { c.MaxWSPerDevice = 2 })
	_, devs := e.setupSpace(2)
	a, b := devs[0], devs[1]
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	wsURL := "ws" + strings.TrimPrefix(e.base, "http") + "/events"

	// token in query string is NOT accepted
	_, res, err := websocket.Dial(ctx, wsURL+"?token="+b.token, nil)
	if err == nil || res == nil || res.StatusCode != 401 {
		t.Fatalf("query token must be rejected: %v", err)
	}
	hdr := http.Header{"Authorization": {"Bearer " + b.token}}
	c, _, err := websocket.Dial(ctx, wsURL, &websocket.DialOptions{HTTPHeader: hdr})
	if err != nil {
		t.Fatal(err)
	}
	defer c.CloseNow()
	read := func() map[string]any {
		_, data, err := c.Read(ctx)
		if err != nil {
			t.Fatal(err)
		}
		var m map[string]any
		json.Unmarshal(data, &m)
		return m
	}
	if m := read(); m["t"] != "hello" {
		t.Fatalf("hello: %v", m)
	}
	p := newPayload(10, 10)
	seq := e.send(a.token, p, "all")
	for {
		m := read()
		if m["t"] == "ping" {
			continue
		}
		if m["t"] != "new" || int64(m["seq"].(float64)) != seq {
			t.Fatalf("event: %v", m)
		}
		break
	}
	// ping arrives (WSPing=200ms in tests)
	for m := read(); m["t"] != "ping"; m = read() {
	}

	// connection limit per device
	c2, _, err := websocket.Dial(ctx, wsURL, &websocket.DialOptions{HTTPHeader: hdr})
	if err != nil {
		t.Fatal(err)
	}
	defer c2.CloseNow()
	_, res, err = websocket.Dial(ctx, wsURL, &websocket.DialOptions{HTTPHeader: hdr})
	if err == nil || res.StatusCode != 429 {
		t.Fatalf("expected 429 on 3rd WS, got %v", err)
	}

	// revocation closes the socket
	e.expect(e.do("DELETE", "/devices/"+b.id, a.token, nil, nil), 204)
	for {
		_, _, err := c.Read(ctx)
		if err != nil {
			if websocket.CloseStatus(err) != 4403 {
				t.Fatalf("expected close 4403, got %v", err)
			}
			break
		}
	}
}

func TestRateLimitAuth(t *testing.T) {
	e := newEnv(t, func(c *config.Config) { c.RateAuthPerMin = 5 })
	d := newDevice()
	for i := 0; i < 5; i++ {
		e.expect(e.do("POST", "/auth/challenge", "", map[string]any{"device_id": d.id}, nil), 200)
	}
	r := e.expect(e.do("POST", "/auth/challenge", "", map[string]any{"device_id": d.id}, nil), 429)
	if r.hdr.Get("Retry-After") == "" {
		t.Fatal("missing Retry-After")
	}
}

func TestLogsContainNoSecrets(t *testing.T) {
	e := newEnv(t, nil)
	_, devs := e.setupSpace(2)
	a, b := devs[0], devs[1]
	p := newPayload(100, 100)
	e.send(a.token, p, "all")
	e.do("GET", "/feed?after=0", b.token, nil, nil)
	e.do("GET", "/feed", "garbage-token-value", nil, nil)
	logs := e.logs.String()
	if !strings.Contains(logs, `"route"`) {
		t.Fatal("expected access logs")
	}
	for _, secret := range []string{a.token, b.token, "garbage-token-value", "encrypted-meta-", "Bearer"} {
		if strings.Contains(logs, secret) {
			t.Fatalf("log leaks %q", secret)
		}
	}
}

func TestLargeChunkStreams(t *testing.T) {
	// 8 MiB chunk (the max) goes through; body is streamed to disk.
	e := newEnv(t, nil)
	_, devs := e.setupSpace(2)
	p := newPayload(8<<20, 8<<20)
	e.send(devs[0].token, p, "all")
	r := e.expect(e.do("GET", "/items/"+p.id+"/chunks/0", devs[1].token, nil, nil), 200)
	if sha(r.body) != sha(p.chunks[0]) {
		t.Fatal("8 MiB chunk corrupted")
	}
}

func mustJSON(v any) string { b, _ := json.Marshal(v); return string(b) }
