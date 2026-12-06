// Package auth contains the relay's (verification-only) crypto helpers:
// device ids, Ed25519 signature checks, opaque tokens and their hashes.
// The relay never sees content keys; see docs/protocol.md.
package auth

import (
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"regexp"
	"strings"
)

// Signature domain-separation prefixes (docs/protocol.md §Auth).
const (
	AuthSigPrefix = "MBX1-auth"
)

var hex32 = regexp.MustCompile(`^[0-9a-f]{32}$`)

// ValidID32 reports whether s is a lowercase 16-byte hex id (device_id, space_id).
func ValidID32(s string) bool { return hex32.MatchString(s) }

// DeviceID returns hex(SHA-256(pk)[:16]).
func DeviceID(pk []byte) string {
	sum := sha256.Sum256(pk)
	return hex.EncodeToString(sum[:16])
}

// DecodeB64 accepts base64url with or without padding (and std base64 as a courtesy).
func DecodeB64(s string) ([]byte, error) {
	s = strings.TrimRight(s, "=")
	if b, err := base64.RawURLEncoding.DecodeString(s); err == nil {
		return b, nil
	}
	return base64.RawStdEncoding.DecodeString(s)
}

// EncodeB64 encodes as unpadded base64url.
func EncodeB64(b []byte) string { return base64.RawURLEncoding.EncodeToString(b) }

// RandomB64 returns n random bytes as unpadded base64url.
func RandomB64(n int) string {
	b := make([]byte, n)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	return EncodeB64(b)
}

// HashToken returns hex(SHA-256(token)); only hashes are stored in the DB.
func HashToken(tok string) string {
	sum := sha256.Sum256([]byte(tok))
	return hex.EncodeToString(sum[:])
}

// ErrBadKey is returned for malformed public keys.
var ErrBadKey = errors.New("bad ed25519 public key")

// ParsePK decodes and length-checks an Ed25519 public key.
func ParsePK(b64 string) (ed25519.PublicKey, error) {
	b, err := DecodeB64(b64)
	if err != nil || len(b) != ed25519.PublicKeySize {
		return nil, ErrBadKey
	}
	return ed25519.PublicKey(b), nil
}

// AuthMessage builds "MBX1-auth" || nonce(raw bytes) || device_id(ASCII hex).
func AuthMessage(nonce []byte, deviceID string) []byte {
	msg := make([]byte, 0, len(AuthSigPrefix)+len(nonce)+len(deviceID))
	msg = append(msg, AuthSigPrefix...)
	msg = append(msg, nonce...)
	msg = append(msg, deviceID...)
	return msg
}

// VerifyAuth checks an auth-challenge signature.
func VerifyAuth(pk ed25519.PublicKey, nonce []byte, deviceID string, sigB64 string) bool {
	sig, err := DecodeB64(sigB64)
	if err != nil || len(sig) != ed25519.SignatureSize {
		return false
	}
	return ed25519.Verify(pk, AuthMessage(nonce, deviceID), sig)
}
