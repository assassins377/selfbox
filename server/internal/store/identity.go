package store

import (
	"context"
	"database/sql"
	"errors"
	"time"

	"github.com/assassins377/selfbox/server/internal/auth"
)

// Device is a registered device of a space.
type Device struct {
	ID         string
	SpaceID    string
	PK         []byte
	EncProfile []byte
	CreatedAt  int64
	LastSeen   int64
	RevokedAt  *int64
}

// Principal is an authenticated device (from a bearer token).
type Principal struct {
	DeviceID string
	SpaceID  string
}

// CreateBootstrap stores a one-time bootstrap token hash; returns the plaintext token.
func (s *Store) CreateBootstrap(ctx context.Context, ttl time.Duration) (string, error) {
	tok := auth.RandomB64(24)
	_, err := s.DB.ExecContext(ctx, `INSERT INTO bootstrap(token_hash, expires_at) VALUES(?,?)`,
		auth.HashToken(tok), s.now()+int64(ttl/time.Second))
	return tok, err
}

// CreateSpace consumes a bootstrap token and registers the first device.
func (s *Store) CreateSpace(ctx context.Context, bootstrapTok, spaceID string, pk, encProfile []byte) (string, error) {
	devID := auth.DeviceID(pk)
	now := s.now()
	err := s.Tx(ctx, func(tx *sql.Tx) error {
		var exp int64
		var used sql.NullInt64
		err := tx.QueryRowContext(ctx, `SELECT expires_at, used_at FROM bootstrap WHERE token_hash=?`, auth.HashToken(bootstrapTok)).Scan(&exp, &used)
		if errors.Is(err, sql.ErrNoRows) {
			return ErrForbidden
		} else if err != nil {
			return err
		}
		if used.Valid {
			return ErrGone
		}
		if exp < now {
			return ErrForbidden
		}
		var n int
		if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM spaces WHERE space_id=?`, spaceID).Scan(&n); err != nil {
			return err
		}
		if n > 0 {
			return ErrConflict
		}
		if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM devices WHERE device_id=?`, devID).Scan(&n); err != nil {
			return err
		}
		if n > 0 {
			return ErrConflict
		}
		if _, err := tx.ExecContext(ctx, `UPDATE bootstrap SET used_at=? WHERE token_hash=?`, now, auth.HashToken(bootstrapTok)); err != nil {
			return err
		}
		if _, err := tx.ExecContext(ctx, `INSERT INTO spaces(space_id, created_at) VALUES(?,?)`, spaceID, now); err != nil {
			return err
		}
		_, err = tx.ExecContext(ctx, `INSERT INTO devices(device_id, space_id, pk, enc_profile, created_at, last_seen) VALUES(?,?,?,?,?,?)`,
			devID, spaceID, pk, encProfile, now, now)
		return err
	})
	return devID, err
}

// CreateInvite issues a one-time invite for the caller's space.
func (s *Store) CreateInvite(ctx context.Context, p Principal, ttl time.Duration) (string, error) {
	tok := auth.RandomB64(24)
	_, err := s.DB.ExecContext(ctx, `INSERT INTO invites(token_hash, space_id, created_by, expires_at) VALUES(?,?,?,?)`,
		auth.HashToken(tok), p.SpaceID, p.DeviceID, s.now()+int64(ttl/time.Second))
	return tok, err
}

// JoinDevice consumes an invite and registers a new device.
// Unknown/expired invite -> ErrForbidden, already used -> ErrGone.
func (s *Store) JoinDevice(ctx context.Context, spaceID, inviteTok string, pk, encProfile []byte) (string, error) {
	devID := auth.DeviceID(pk)
	now := s.now()
	err := s.Tx(ctx, func(tx *sql.Tx) error {
		var space string
		var exp int64
		var used sql.NullInt64
		err := tx.QueryRowContext(ctx, `SELECT space_id, expires_at, used_at FROM invites WHERE token_hash=?`, auth.HashToken(inviteTok)).Scan(&space, &exp, &used)
		if errors.Is(err, sql.ErrNoRows) || (err == nil && space != spaceID) {
			return ErrForbidden
		} else if err != nil {
			return err
		}
		if used.Valid {
			return ErrGone
		}
		if exp < now {
			return ErrForbidden
		}
		var n int
		if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM devices WHERE device_id=?`, devID).Scan(&n); err != nil {
			return err
		}
		if n > 0 {
			return ErrConflict
		}
		if _, err := tx.ExecContext(ctx, `UPDATE invites SET used_at=? WHERE token_hash=?`, now, auth.HashToken(inviteTok)); err != nil {
			return err
		}
		_, err = tx.ExecContext(ctx, `INSERT INTO devices(device_id, space_id, pk, enc_profile, created_at, last_seen) VALUES(?,?,?,?,?,?)`,
			devID, spaceID, pk, encProfile, now, now)
		return err
	})
	return devID, err
}

// GetDevice loads one device.
func (s *Store) GetDevice(ctx context.Context, id string) (*Device, error) {
	d := &Device{}
	var rev sql.NullInt64
	err := s.DB.QueryRowContext(ctx, `SELECT device_id, space_id, pk, enc_profile, created_at, last_seen, revoked_at FROM devices WHERE device_id=?`, id).
		Scan(&d.ID, &d.SpaceID, &d.PK, &d.EncProfile, &d.CreatedAt, &d.LastSeen, &rev)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	if rev.Valid {
		d.RevokedAt = &rev.Int64
	}
	return d, err
}

// ListDevices lists the devices of a space (empty space = all spaces, for the CLI).
func (s *Store) ListDevices(ctx context.Context, spaceID string) ([]Device, error) {
	q := `SELECT device_id, space_id, pk, enc_profile, created_at, last_seen, revoked_at FROM devices`
	args := []any{}
	if spaceID != "" {
		q += ` WHERE space_id=?`
		args = append(args, spaceID)
	}
	rows, err := s.DB.QueryContext(ctx, q+` ORDER BY created_at, device_id`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []Device
	for rows.Next() {
		var d Device
		var rev sql.NullInt64
		if err := rows.Scan(&d.ID, &d.SpaceID, &d.PK, &d.EncProfile, &d.CreatedAt, &d.LastSeen, &rev); err != nil {
			return nil, err
		}
		if rev.Valid {
			d.RevokedAt = &rev.Int64
		}
		out = append(out, d)
	}
	return out, rows.Err()
}

// RevokeDevice marks a device of the caller's space as revoked. Its tokens stay
// in the DB until expiry so that requests get 403 (revoked) instead of 401.
func (s *Store) RevokeDevice(ctx context.Context, p Principal, id string) error {
	res, err := s.DB.ExecContext(ctx, `UPDATE devices SET revoked_at=? WHERE device_id=? AND space_id=? AND revoked_at IS NULL`, s.now(), id, p.SpaceID)
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return ErrNotFound
	}
	return nil
}

// CreateChallenge stores a nonce for a device (stored even for unknown ids,
// so the endpoint does not reveal which devices exist).
func (s *Store) CreateChallenge(ctx context.Context, deviceID string, ttl time.Duration) (string, error) {
	nonce := auth.RandomB64(32)
	_, err := s.DB.ExecContext(ctx, `INSERT INTO challenges(nonce, device_id, expires_at) VALUES(?,?,?)`, nonce, deviceID, s.now()+int64(ttl/time.Second))
	return nonce, err
}

// IssueToken verifies a signed challenge and issues a bearer token.
func (s *Store) IssueToken(ctx context.Context, deviceID, nonceB64, sigB64 string, ttl time.Duration) (string, error) {
	now := s.now()
	var tok string
	err := s.Tx(ctx, func(tx *sql.Tx) error {
		var dev string
		var exp int64
		err := tx.QueryRowContext(ctx, `SELECT device_id, expires_at FROM challenges WHERE nonce=?`, nonceB64).Scan(&dev, &exp)
		if errors.Is(err, sql.ErrNoRows) {
			return ErrForbidden
		} else if err != nil {
			return err
		}
		// One attempt per challenge.
		if _, err := tx.ExecContext(ctx, `DELETE FROM challenges WHERE nonce=?`, nonceB64); err != nil {
			return err
		}
		if dev != deviceID || exp < now {
			return ErrForbidden
		}
		var pk []byte
		var space string
		var rev sql.NullInt64
		err = tx.QueryRowContext(ctx, `SELECT pk, space_id, revoked_at FROM devices WHERE device_id=?`, deviceID).Scan(&pk, &space, &rev)
		if errors.Is(err, sql.ErrNoRows) {
			return ErrForbidden
		} else if err != nil {
			return err
		}
		nonce, err := auth.DecodeB64(nonceB64)
		if err != nil || !auth.VerifyAuth(pk, nonce, deviceID, sigB64) {
			return ErrForbidden
		}
		if rev.Valid {
			return ErrRevoked
		}
		tok = auth.RandomB64(32)
		_, err = tx.ExecContext(ctx, `INSERT INTO tokens(token_hash, device_id, space_id, expires_at) VALUES(?,?,?,?)`,
			auth.HashToken(tok), deviceID, space, now+int64(ttl/time.Second))
		return err
	})
	if err != nil {
		return "", err
	}
	return tok, nil
}

// Authenticate resolves a bearer token. Expired/unknown -> ErrForbidden (HTTP 401),
// revoked device -> ErrRevoked (HTTP 403).
func (s *Store) Authenticate(ctx context.Context, tok string) (Principal, error) {
	var p Principal
	var exp, lastSeen int64
	var rev sql.NullInt64
	err := s.DB.QueryRowContext(ctx, `SELECT t.device_id, t.space_id, t.expires_at, d.last_seen, d.revoked_at
		FROM tokens t JOIN devices d ON d.device_id=t.device_id WHERE t.token_hash=?`, auth.HashToken(tok)).
		Scan(&p.DeviceID, &p.SpaceID, &exp, &lastSeen, &rev)
	if errors.Is(err, sql.ErrNoRows) {
		return p, ErrForbidden
	} else if err != nil {
		return p, err
	}
	now := s.now()
	if exp < now {
		return p, ErrForbidden
	}
	if rev.Valid {
		return p, ErrRevoked
	}
	if now-lastSeen > 60 {
		_, _ = s.DB.ExecContext(ctx, `UPDATE devices SET last_seen=? WHERE device_id=?`, now, p.DeviceID)
	}
	return p, nil
}
