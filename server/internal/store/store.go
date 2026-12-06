// Package store is the relay's SQLite persistence (modernc.org/sqlite, no CGO).
package store

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"time"

	"github.com/pressly/goose/v3"
	_ "modernc.org/sqlite" // driver "sqlite"

	"github.com/assassins377/selfbox/server/migrations"
)

// Domain errors mapped to HTTP codes by the api package.
var (
	ErrNotFound  = errors.New("not found")
	ErrConflict  = errors.New("conflict")
	ErrGone      = errors.New("gone")
	ErrForbidden = errors.New("forbidden")
	ErrRevoked   = errors.New("device revoked")
	ErrQuota     = errors.New("space quota exceeded")
	ErrInvalid   = errors.New("invalid")
)

// Store wraps the database handle and a clock (overridable in tests).
type Store struct {
	DB  *sql.DB
	Now func() time.Time
}

// Open opens (creating if needed) <dataDir>/relay.sqlite and applies migrations.
func Open(ctx context.Context, dataDir string) (*Store, error) {
	if err := os.MkdirAll(dataDir, 0o700); err != nil {
		return nil, err
	}
	path := filepath.Join(dataDir, "relay.sqlite")
	dsn := fmt.Sprintf("file:%s?_pragma=busy_timeout(10000)&_pragma=journal_mode(WAL)&_pragma=foreign_keys(1)&_pragma=synchronous(NORMAL)&_txlock=immediate", path)
	db, err := sql.Open("sqlite", dsn)
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(4)
	if err := db.PingContext(ctx); err != nil {
		db.Close()
		return nil, err
	}
	prov, err := goose.NewProvider(goose.DialectSQLite3, db, migrations.FS)
	if err != nil {
		db.Close()
		return nil, err
	}
	if _, err := prov.Up(ctx); err != nil {
		db.Close()
		return nil, fmt.Errorf("migrate: %w", err)
	}
	return &Store{DB: db, Now: time.Now}, nil
}

// Close closes the DB.
func (s *Store) Close() error { return s.DB.Close() }

func (s *Store) now() int64 { return s.Now().Unix() }

// Tx runs fn in an IMMEDIATE transaction.
func (s *Store) Tx(ctx context.Context, fn func(tx *sql.Tx) error) error {
	tx, err := s.DB.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	if err := fn(tx); err != nil {
		tx.Rollback()
		return err
	}
	return tx.Commit()
}
