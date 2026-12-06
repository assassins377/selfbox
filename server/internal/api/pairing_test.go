package api_test

import (
	"strings"
	"testing"
	"time"

	"github.com/assassins377/selfbox/server/internal/auth"
	"github.com/assassins377/selfbox/server/internal/config"
)

func blobB64(n int) string {
	b := make([]byte, n)
	for i := range b {
		b[i] = byte(i*7 + 1)
	}
	return auth.EncodeB64(b)
}

func TestPairingMailboxFlow(t *testing.T) {
	e := newEnv(t, nil)
	_, devs := e.setupSpace(1)
	a := devs[0]

	// New device (unauthenticated) registers its request.
	r := e.expect(e.do("POST", "/pair/requests", "", map[string]any{"rid": "k7q29x", "req": blobB64(120)}, nil), 201).json(t)
	if int(r["expires_in"].(float64)) != 600 {
		t.Fatalf("ttl: %v", r)
	}
	// Anyone can read the (ciphertext) request; not delivered yet.
	g := e.expect(e.do("GET", "/pair/requests/k7q29x", "", nil, nil), 200).json(t)
	if g["req"] != blobB64(120) || g["delivered"] != false || g["resp"] != nil {
		t.Fatalf("get: %v", g)
	}
	// Duplicate id is refused.
	e.expect(e.do("POST", "/pair/requests", "", map[string]any{"rid": "k7q29x", "req": blobB64(10)}, nil), 409)

	// Delivering needs a device token.
	e.expect(e.do("POST", "/pair/requests/k7q29x/deliver", "", map[string]any{"resp": blobB64(300)}, nil), 401)
	e.expect(e.do("POST", "/pair/requests/k7q29x/deliver", a.token, map[string]any{"resp": blobB64(300)}, nil), 204)
	// Single use.
	e.expect(e.do("POST", "/pair/requests/k7q29x/deliver", a.token, map[string]any{"resp": blobB64(300)}, nil), 409)
	g = e.expect(e.do("GET", "/pair/requests/k7q29x", "", nil, nil), 200).json(t)
	if g["resp"] != blobB64(300) || g["delivered"] != true {
		t.Fatalf("get after deliver: %v", g)
	}
	// A delivered entry is dropped after a short grace, long before the TTL.
	e.advance(3 * time.Minute)
	e.expect(e.do("GET", "/pair/requests/k7q29x", "", nil, nil), 404)
}

func TestPairingValidation(t *testing.T) {
	e := newEnv(t, nil)
	_, devs := e.setupSpace(1)
	a := devs[0]
	for _, rid := range []string{"", "abc", "ABCDEF", "k7q29xx", "k7q2i9", "k7q2l9", "k7q2o9", "k7q2u9", "k7q 29"} {
		e.expect(e.do("POST", "/pair/requests", "", map[string]any{"rid": rid, "req": blobB64(10)}, nil), 400)
	}
	e.expect(e.do("POST", "/pair/requests", "", map[string]any{"rid": "abcdef", "req": ""}, nil), 400)
	e.expect(e.do("POST", "/pair/requests", "", map[string]any{"rid": "abcdef", "req": blobB64(1025)}, nil), 400)
	e.expect(e.do("POST", "/pair/requests", "", map[string]any{"rid": "abcdef", "req": "!!"}, nil), 400)
	e.expect(e.do("POST", "/pair/requests", "", []byte("{"), nil), 400)
	e.expect(e.do("POST", "/pair/requests", "", map[string]any{"rid": "abcdef", "req": blobB64(1024)}, nil), 201)
	// unknown / malformed ids
	e.expect(e.do("GET", "/pair/requests/zzzzzz", "", nil, nil), 404)
	e.expect(e.do("GET", "/pair/requests/NOPE", "", nil, nil), 404)
	e.expect(e.do("GET", "/pair/requests/abcdef?wait=-1", "", nil, nil), 400)
	e.expect(e.do("POST", "/pair/requests/zzzzzz/deliver", a.token, map[string]any{"resp": blobB64(10)}, nil), 404)
	e.expect(e.do("POST", "/pair/requests/abcdef/deliver", a.token, map[string]any{"resp": ""}, nil), 400)
	e.expect(e.do("POST", "/pair/requests/abcdef/deliver", a.token, map[string]any{"resp": blobB64(4097)}, nil), 400)
	// the failed attempts did not burn the request
	e.expect(e.do("POST", "/pair/requests/abcdef/deliver", a.token, map[string]any{"resp": blobB64(4096)}, nil), 204)
}

func TestPairingExpiresAndJanitor(t *testing.T) {
	e := newEnv(t, nil)
	_, devs := e.setupSpace(1)
	a := devs[0]
	e.expect(e.do("POST", "/pair/requests", "", map[string]any{"rid": "aaaaaa", "req": blobB64(50)}, nil), 201)
	e.advance(e.cfg.PairTTL - time.Second)
	e.expect(e.do("GET", "/pair/requests/aaaaaa", "", nil, nil), 200)
	e.advance(2 * time.Second)
	e.expect(e.do("GET", "/pair/requests/aaaaaa", "", nil, nil), 404)
	e.expect(e.do("POST", "/pair/requests/aaaaaa/deliver", a.token, map[string]any{"resp": blobB64(10)}, nil), 404)
	// the id can be reused once the old row is gone (swept at create time)
	e.expect(e.do("POST", "/pair/requests", "", map[string]any{"rid": "aaaaaa", "req": blobB64(50)}, nil), 201)

	e.expect(e.do("POST", "/pair/requests", "", map[string]any{"rid": "bbbbbb", "req": blobB64(50)}, nil), 201)
	e.advance(e.cfg.PairTTL + time.Minute)
	rep, err := e.jan.RunOnce(t.Context(), false)
	if err != nil {
		t.Fatal(err)
	}
	if rep.AuthRows < 2 {
		t.Fatalf("janitor should sweep expired pairing rows, got %d", rep.AuthRows)
	}
	var n int
	if err := e.st.DB.QueryRow(`SELECT count(*) FROM pair_requests`).Scan(&n); err != nil || n != 0 {
		t.Fatalf("rows left: %d %v", n, err)
	}
}

func TestPairingLongPoll(t *testing.T) {
	e := newEnv(t, nil)
	_, devs := e.setupSpace(1)
	a := devs[0]
	e.expect(e.do("POST", "/pair/requests", "", map[string]any{"rid": "q1w2e3", "req": blobB64(50)}, nil), 201)

	done := make(chan resp, 1)
	start := time.Now()
	go func() { done <- e.do("GET", "/pair/requests/q1w2e3?wait=10", "", nil, nil) }()
	time.Sleep(300 * time.Millisecond)
	e.expect(e.do("POST", "/pair/requests/q1w2e3/deliver", a.token, map[string]any{"resp": blobB64(90)}, nil), 204)
	select {
	case r := <-done:
		if r.code != 200 || r.json(t)["resp"] != blobB64(90) {
			t.Fatalf("long-poll: %d %s", r.code, r.body)
		}
		if time.Since(start) > 4*time.Second {
			t.Fatal("did not wake up early")
		}
	case <-time.After(8 * time.Second):
		t.Fatal("long-poll timeout")
	}

	// no answer: returns after the wait with resp absent
	e.expect(e.do("POST", "/pair/requests", "", map[string]any{"rid": "r5t6y7", "req": blobB64(50)}, nil), 201)
	start = time.Now()
	g := e.expect(e.do("GET", "/pair/requests/r5t6y7?wait=1", "", nil, nil), 200).json(t)
	if g["resp"] != nil || time.Since(start) < 900*time.Millisecond {
		t.Fatalf("expected an empty answer after ~1s: %v", g)
	}
}

func TestPairingCapacityAndRateLimits(t *testing.T) {
	e := newEnv(t, func(c *config.Config) { c.PairMaxPending = 3; c.RatePairCreate = 1000 })
	for _, rid := range []string{"aaaaa1", "aaaaa2", "aaaaa3"} {
		e.expect(e.do("POST", "/pair/requests", "", map[string]any{"rid": rid, "req": blobB64(20)}, nil), 201)
	}
	r := e.expect(e.do("POST", "/pair/requests", "", map[string]any{"rid": "aaaaa4", "req": blobB64(20)}, nil), 429)
	if r.hdr.Get("Retry-After") == "" || !strings.Contains(string(r.body), "pair_capacity") {
		t.Fatalf("capacity: %s", r.body)
	}
	// expired rows free capacity
	e.advance(e.cfg.PairTTL + time.Second)
	e.expect(e.do("POST", "/pair/requests", "", map[string]any{"rid": "aaaaa4", "req": blobB64(20)}, nil), 201)

	e2 := newEnv(t, func(c *config.Config) { c.RatePairCreate = 3; c.RatePairPoll = 4 })
	for i := 0; i < 3; i++ {
		e2.expect(e2.do("POST", "/pair/requests", "", map[string]any{"rid": "bbbbb" + string(rune('1'+i)), "req": blobB64(20)}, nil), 201)
	}
	r = e2.expect(e2.do("POST", "/pair/requests", "", map[string]any{"rid": "bbbbb9", "req": blobB64(20)}, nil), 429)
	if r.hdr.Get("Retry-After") == "" {
		t.Fatal("missing Retry-After")
	}
	for i := 0; i < 4; i++ {
		e2.expect(e2.do("GET", "/pair/requests/bbbbb1", "", nil, nil), 200)
	}
	e2.expect(e2.do("GET", "/pair/requests/bbbbb1", "", nil, nil), 429)
}

func TestPairingLogsContainNoSecrets(t *testing.T) {
	e := newEnv(t, nil)
	_, devs := e.setupSpace(1)
	e.expect(e.do("POST", "/pair/requests", "", map[string]any{"rid": "h8j9k2", "req": blobB64(33)}, nil), 201)
	e.expect(e.do("GET", "/pair/requests/h8j9k2", "", nil, nil), 200)
	e.expect(e.do("POST", "/pair/requests/h8j9k2/deliver", devs[0].token, map[string]any{"resp": blobB64(44)}, nil), 204)
	logs := e.logs.String()
	for _, secret := range []string{"h8j9k2", blobB64(33), blobB64(44)} {
		if strings.Contains(logs, secret) {
			t.Fatalf("log leaks %q", secret)
		}
	}
	if !strings.Contains(logs, "/pair/requests/{rid}") {
		t.Fatal("expected route pattern in the access log")
	}
}
