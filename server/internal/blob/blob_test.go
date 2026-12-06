package blob

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"io"
	"os"
	"path/filepath"
	"testing"
)

func TestWriteVerifiesSizeAndHash(t *testing.T) {
	s, err := New(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	data := bytes.Repeat([]byte("abc"), 1000)
	sum := sha256.Sum256(data)
	h := hex.EncodeToString(sum[:])
	if err := s.Write("sp", "it", 0, bytes.NewReader(data), int64(len(data)), h); err != nil {
		t.Fatal(err)
	}
	f, _ := s.Open("sp", "it", 0)
	got, _ := io.ReadAll(f)
	f.Close()
	if !bytes.Equal(got, data) {
		t.Fatal("roundtrip")
	}
	if err := s.Write("sp", "it", 1, bytes.NewReader(data), int64(len(data))-1, h); !errors.Is(err, ErrSize) {
		t.Fatalf("oversize: %v", err)
	}
	if err := s.Write("sp", "it", 1, bytes.NewReader(data[:10]), int64(len(data)), h); !errors.Is(err, ErrSize) {
		t.Fatalf("short: %v", err)
	}
	if err := s.Write("sp", "it", 1, bytes.NewReader(data), int64(len(data)), hex.EncodeToString(make([]byte, 32))); !errors.Is(err, ErrHash) {
		t.Fatalf("hash: %v", err)
	}
	entries, _ := os.ReadDir(filepath.Join(s.Root(), "sp", "it"))
	if len(entries) != 1 {
		t.Fatalf("expected only 0.bin, got %d entries", len(entries))
	}
	if err := s.RemoveItem("sp", "it"); err != nil {
		t.Fatal(err)
	}
}
