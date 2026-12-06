// Package blob stores encrypted chunks on disk:
// <root>/blobs/<space>/<item>/<n>.bin, written via temp file + fsync + rename.
package blob

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strconv"
)

// Store is a directory-backed chunk store.
type Store struct{ root string }

// New creates the blobs directory under dataDir.
func New(dataDir string) (*Store, error) {
	root := filepath.Join(dataDir, "blobs")
	if err := os.MkdirAll(root, 0o700); err != nil {
		return nil, err
	}
	return &Store{root: root}, nil
}

// Root returns the blobs root directory.
func (s *Store) Root() string { return s.root }

// ItemDir returns the directory for one item. Ids must be validated by the caller.
func (s *Store) ItemDir(space, item string) string {
	return filepath.Join(s.root, space, item)
}

// ChunkPath returns the final path of chunk n.
func (s *Store) ChunkPath(space, item string, n int) string {
	return filepath.Join(s.ItemDir(space, item), strconv.Itoa(n)+".bin")
}

// ErrSize means the body length differs from the expected chunk size.
var ErrSize = errors.New("chunk size mismatch")

// ErrHash means the body hash differs from X-Chunk-Sha256.
var ErrHash = errors.New("chunk sha256 mismatch")

// Write streams r into chunk n, verifying exact size and SHA-256 (hex) before
// atomically publishing it. Nothing is buffered in memory beyond io.Copy's buffer.
func (s *Store) Write(space, item string, n int, r io.Reader, wantSize int64, wantSHA string) error {
	dir := s.ItemDir(space, item)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(dir, fmt.Sprintf(".%d-*.tmp", n))
	if err != nil {
		return err
	}
	ok := false
	defer func() {
		if !ok {
			tmp.Close()
			os.Remove(tmp.Name())
		}
	}()
	h := sha256.New()
	// Read at most wantSize+1 bytes to detect oversize bodies.
	written, err := io.Copy(io.MultiWriter(tmp, h), io.LimitReader(r, wantSize+1))
	if err != nil {
		return err
	}
	if written != wantSize {
		return ErrSize
	}
	if hex.EncodeToString(h.Sum(nil)) != wantSHA {
		return ErrHash
	}
	if err := tmp.Sync(); err != nil {
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	if err := os.Rename(tmp.Name(), s.ChunkPath(space, item, n)); err != nil {
		return err
	}
	ok = true
	if d, err := os.Open(dir); err == nil {
		_ = d.Sync()
		d.Close()
	}
	return nil
}

// Open opens chunk n for reading.
func (s *Store) Open(space, item string, n int) (*os.File, error) {
	return os.Open(s.ChunkPath(space, item, n))
}

// RemoveItem deletes all chunks of an item.
func (s *Store) RemoveItem(space, item string) error {
	return os.RemoveAll(s.ItemDir(space, item))
}

// Walk lists every <space>/<item> directory present on disk.
func (s *Store) Walk(fn func(space, item string)) error {
	spaces, err := os.ReadDir(s.root)
	if err != nil {
		return err
	}
	for _, sp := range spaces {
		if !sp.IsDir() {
			continue
		}
		items, err := os.ReadDir(filepath.Join(s.root, sp.Name()))
		if err != nil {
			continue
		}
		for _, it := range items {
			if it.IsDir() {
				fn(sp.Name(), it.Name())
			}
		}
		if len(items) == 0 {
			os.Remove(filepath.Join(s.root, sp.Name()))
		}
	}
	return nil
}
