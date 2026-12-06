package store

import (
	"context"
	"database/sql"
	"errors"
	"time"
)

// PairRequest is one reverse-pairing mailbox entry. Both blobs are opaque
// ciphertext: the relay never sees K_space, device names or invite tokens.
type PairRequest struct {
	RID         string
	Req         []byte
	Resp        []byte
	ExpiresAt   int64
	DeliveredAt *int64
}

// pairDeliveredGrace is how long a delivered entry stays readable so the new
// device can fetch it once more after a flaky connection.
const pairDeliveredGrace = 2 * time.Minute

// ErrCapacity is returned when too many pairing requests are pending.
var ErrCapacity = errors.New("pairing capacity reached")

// CreatePairRequest stores a new request. Duplicate rid -> ErrConflict,
// too many live requests -> ErrCapacity.
func (s *Store) CreatePairRequest(ctx context.Context, rid string, req []byte, ttl time.Duration, maxPending int) error {
	now := s.now()
	return s.Tx(ctx, func(tx *sql.Tx) error {
		// Opportunistic cleanup keeps the capacity count honest between janitor runs.
		if _, err := tx.ExecContext(ctx, `DELETE FROM pair_requests WHERE expires_at < ?`, now); err != nil {
			return err
		}
		var n int
		if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM pair_requests WHERE rid=?`, rid).Scan(&n); err != nil {
			return err
		}
		if n > 0 {
			return ErrConflict
		}
		if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM pair_requests`).Scan(&n); err != nil {
			return err
		}
		if n >= maxPending {
			return ErrCapacity
		}
		_, err := tx.ExecContext(ctx, `INSERT INTO pair_requests(rid, req, created_at, expires_at) VALUES(?,?,?,?)`,
			rid, req, now, now+int64(ttl/time.Second))
		return err
	})
}

// GetPairRequest loads a live (unexpired) request, or ErrNotFound.
func (s *Store) GetPairRequest(ctx context.Context, rid string) (*PairRequest, error) {
	p := &PairRequest{RID: rid}
	var del sql.NullInt64
	err := s.DB.QueryRowContext(ctx, `SELECT req, resp, expires_at, delivered_at FROM pair_requests WHERE rid=? AND expires_at >= ?`,
		rid, s.now()).Scan(&p.Req, &p.Resp, &p.ExpiresAt, &del)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, err
	}
	if del.Valid {
		p.DeliveredAt = &del.Int64
	}
	return p, nil
}

// DeliverPair stores the response exactly once. Missing/expired -> ErrNotFound,
// already delivered -> ErrConflict. The entry is shortened to a short grace
// period so a delivered response does not linger.
func (s *Store) DeliverPair(ctx context.Context, rid string, resp []byte) error {
	now := s.now()
	return s.Tx(ctx, func(tx *sql.Tx) error {
		var del sql.NullInt64
		var exp int64
		err := tx.QueryRowContext(ctx, `SELECT expires_at, delivered_at FROM pair_requests WHERE rid=?`, rid).Scan(&exp, &del)
		if errors.Is(err, sql.ErrNoRows) || (err == nil && exp < now) {
			return ErrNotFound
		} else if err != nil {
			return err
		}
		if del.Valid {
			return ErrConflict
		}
		newExp := min(exp, now+int64(pairDeliveredGrace/time.Second))
		_, err = tx.ExecContext(ctx, `UPDATE pair_requests SET resp=?, delivered_at=?, expires_at=? WHERE rid=?`, resp, now, newExp, rid)
		return err
	})
}
