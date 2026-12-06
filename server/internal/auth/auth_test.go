package auth

import (
	"crypto/ed25519"
	"crypto/rand"
	"testing"
)

func TestDeviceIDAndSignature(t *testing.T) {
	pk, sk, _ := ed25519.GenerateKey(rand.Reader)
	id := DeviceID(pk)
	if !ValidID32(id) {
		t.Fatalf("bad id %q", id)
	}
	nonce := make([]byte, 32)
	rand.Read(nonce)
	sig := EncodeB64(ed25519.Sign(sk, AuthMessage(nonce, id)))
	if !VerifyAuth(pk, nonce, id, sig) {
		t.Fatal("valid signature rejected")
	}
	if VerifyAuth(pk, nonce, DeviceID([]byte("other")), sig) {
		t.Fatal("signature bound to device_id")
	}
	nonce[0] ^= 1
	if VerifyAuth(pk, nonce, id, sig) {
		t.Fatal("tampered nonce accepted")
	}
	if _, err := ParsePK(EncodeB64(pk) + "=="); err != nil {
		t.Fatal("padded b64 should parse")
	}
	if _, err := ParsePK("AAAA"); err == nil {
		t.Fatal("short pk accepted")
	}
}
