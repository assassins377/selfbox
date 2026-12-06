package store

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"slices"
	"strings"
)

// Item is a mailbox element (encrypted manifest + chunk bookkeeping).
type Item struct {
	ID          string
	SpaceID     string
	SenderID    string
	Recipients  []string // nil = "all"
	ChunkSize   int64
	ChunkCount  int
	CipherSize  int64
	Meta        []byte
	Inline      []byte
	TTL         int64
	Charged     int64
	BodyHash    string
	State       string
	Seq         *int64
	CreatedAt   int64
	CommittedAt *int64
	ExpiresAt   *int64
	DeletedAt   *int64
}

// Item states.
const (
	StateUploading = "uploading"
	StateCommitted = "committed"
	StateDeleted   = "deleted"
)

// Chunk is a stored chunk record.
type Chunk struct {
	N      int
	Size   int64
	SHA256 string
}

// ExpectedChunkSize returns the exact ciphertext size of chunk n.
func (it *Item) ExpectedChunkSize(n int) int64 {
	if n < it.ChunkCount-1 {
		return it.ChunkSize
	}
	return it.CipherSize - int64(it.ChunkCount-1)*it.ChunkSize
}

// RecipientsAll reports whether the item goes to every device of the space.
func (it *Item) RecipientsAll() bool { return it.Recipients == nil }

func encodeRecipients(r []string) string {
	if r == nil {
		return "all"
	}
	b, _ := json.Marshal(r)
	return string(b)
}

func decodeRecipients(s string) []string {
	if s == "all" {
		return nil
	}
	var r []string
	_ = json.Unmarshal([]byte(s), &r)
	if r == nil {
		r = []string{}
	}
	return r
}

const itemCols = `item_id, space_id, sender_id, recipients, chunk_size, chunk_count, cipher_size, meta, inline_data,
	ttl_s, charged_bytes, body_hash, state, seq, created_at, committed_at, expires_at, deleted_at`

type scanner interface{ Scan(...any) error }

func scanItem(r scanner) (*Item, error) {
	it := &Item{}
	var rec string
	var seq, cat, eat, dat sql.NullInt64
	if err := r.Scan(&it.ID, &it.SpaceID, &it.SenderID, &rec, &it.ChunkSize, &it.ChunkCount, &it.CipherSize, &it.Meta, &it.Inline,
		&it.TTL, &it.Charged, &it.BodyHash, &it.State, &seq, &it.CreatedAt, &cat, &eat, &dat); err != nil {
		return nil, err
	}
	it.Recipients = decodeRecipients(rec)
	if seq.Valid {
		it.Seq = &seq.Int64
	}
	if cat.Valid {
		it.CommittedAt = &cat.Int64
	}
	if eat.Valid {
		it.ExpiresAt = &eat.Int64
	}
	if dat.Valid {
		it.DeletedAt = &dat.Int64
	}
	return it, nil
}

func getItem(ctx context.Context, q interface {
	QueryRowContext(context.Context, string, ...any) *sql.Row
}, id string) (*Item, error) {
	it, err := scanItem(q.QueryRowContext(ctx, `SELECT `+itemCols+` FROM items WHERE item_id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	return it, err
}

// GetItem loads an item regardless of visibility (callers check access).
func (s *Store) GetItem(ctx context.Context, id string) (*Item, error) { return getItem(ctx, s.DB, id) }

// CanSee reports whether a device may read an item: sender, or listed/"all" recipient.
func (it *Item) CanSee(p Principal) bool {
	if it.SpaceID != p.SpaceID {
		return false
	}
	if it.SenderID == p.DeviceID || it.RecipientsAll() {
		return true
	}
	return slices.Contains(it.Recipients, p.DeviceID)
}

// CreateItem inserts a new uploading item and charges quota.
// Returns (item, created). Same id + same body hash -> (existing, false);
// different body -> ErrConflict.
func (s *Store) CreateItem(ctx context.Context, it *Item, quota int64) (*Item, bool, error) {
	var out *Item
	created := false
	err := s.Tx(ctx, func(tx *sql.Tx) error {
		existing, err := getItem(ctx, tx, it.ID)
		if err == nil {
			if existing.SpaceID != it.SpaceID || existing.SenderID != it.SenderID || existing.BodyHash != it.BodyHash {
				return ErrConflict
			}
			out = existing
			return nil
		} else if !errors.Is(err, ErrNotFound) {
			return err
		}
		if it.Recipients != nil {
			for _, r := range it.Recipients {
				var n int
				if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM devices WHERE device_id=? AND space_id=? AND revoked_at IS NULL`, r, it.SpaceID).Scan(&n); err != nil {
					return err
				}
				if n == 0 {
					return ErrInvalid
				}
			}
		}
		var used int64
		if err := tx.QueryRowContext(ctx, `SELECT used_bytes FROM spaces WHERE space_id=?`, it.SpaceID).Scan(&used); err != nil {
			return err
		}
		if used+it.Charged > quota {
			return ErrQuota
		}
		if _, err := tx.ExecContext(ctx, `UPDATE spaces SET used_bytes=used_bytes+? WHERE space_id=?`, it.Charged, it.SpaceID); err != nil {
			return err
		}
		it.State = StateUploading
		it.CreatedAt = s.now()
		_, err = tx.ExecContext(ctx, `INSERT INTO items(item_id, space_id, sender_id, recipients, chunk_size, chunk_count, cipher_size, meta, inline_data,
			ttl_s, charged_bytes, body_hash, state, created_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
			it.ID, it.SpaceID, it.SenderID, encodeRecipients(it.Recipients), it.ChunkSize, it.ChunkCount, it.CipherSize, it.Meta, it.Inline,
			it.TTL, it.Charged, it.BodyHash, it.State, it.CreatedAt)
		if err != nil {
			return err
		}
		out, created = it, true
		return nil
	})
	return out, created, err
}

// ListChunks returns stored chunks of an item ordered by n.
func (s *Store) ListChunks(ctx context.Context, itemID string) ([]Chunk, error) {
	rows, err := s.DB.QueryContext(ctx, `SELECT n, size, sha256 FROM chunks WHERE item_id=? ORDER BY n`, itemID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []Chunk
	for rows.Next() {
		var c Chunk
		if err := rows.Scan(&c.N, &c.Size, &c.SHA256); err != nil {
			return nil, err
		}
		out = append(out, c)
	}
	return out, rows.Err()
}

// GetChunk returns one chunk record.
func (s *Store) GetChunk(ctx context.Context, itemID string, n int) (*Chunk, error) {
	c := &Chunk{N: n}
	err := s.DB.QueryRowContext(ctx, `SELECT size, sha256 FROM chunks WHERE item_id=? AND n=?`, itemID, n).Scan(&c.Size, &c.SHA256)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	return c, err
}

// PutChunk records a chunk after its blob was written.
func (s *Store) PutChunk(ctx context.Context, itemID string, c Chunk) error {
	_, err := s.DB.ExecContext(ctx, `INSERT INTO chunks(item_id, n, size, sha256) VALUES(?,?,?,?)
		ON CONFLICT(item_id, n) DO UPDATE SET size=excluded.size, sha256=excluded.sha256`, itemID, c.N, c.Size, c.SHA256)
	return err
}

// CommitResult is returned by Commit.
type CommitResult struct {
	Seq     int64
	Missing []int
	Already bool
}

// Commit verifies completeness, assigns the space's next seq, and creates deliveries.
func (s *Store) Commit(ctx context.Context, p Principal, id string) (*CommitResult, error) {
	res := &CommitResult{}
	err := s.Tx(ctx, func(tx *sql.Tx) error {
		it, err := getItem(ctx, tx, id)
		if err != nil {
			return err
		}
		if it.SpaceID != p.SpaceID || it.SenderID != p.DeviceID {
			return ErrNotFound
		}
		switch it.State {
		case StateCommitted:
			res.Seq, res.Already = *it.Seq, true
			return nil
		case StateDeleted:
			return ErrGone
		}
		present := map[int]bool{}
		rows, err := tx.QueryContext(ctx, `SELECT n FROM chunks WHERE item_id=?`, id)
		if err != nil {
			return err
		}
		for rows.Next() {
			var n int
			if err := rows.Scan(&n); err != nil {
				rows.Close()
				return err
			}
			present[n] = true
		}
		rows.Close()
		for n := 0; n < it.ChunkCount; n++ {
			if !present[n] {
				res.Missing = append(res.Missing, n)
			}
		}
		if len(res.Missing) > 0 {
			return ErrConflict
		}
		if err := tx.QueryRowContext(ctx, `UPDATE spaces SET next_seq=next_seq+1 WHERE space_id=? RETURNING next_seq-1`, it.SpaceID).Scan(&res.Seq); err != nil {
			return err
		}
		now := s.now()
		if _, err := tx.ExecContext(ctx, `UPDATE items SET state=?, seq=?, committed_at=?, expires_at=? WHERE item_id=?`,
			StateCommitted, res.Seq, now, now+it.TTL, id); err != nil {
			return err
		}
		var recips []string
		if it.RecipientsAll() {
			rows, err := tx.QueryContext(ctx, `SELECT device_id FROM devices WHERE space_id=? AND revoked_at IS NULL AND device_id<>?`, it.SpaceID, it.SenderID)
			if err != nil {
				return err
			}
			for rows.Next() {
				var d string
				if err := rows.Scan(&d); err != nil {
					rows.Close()
					return err
				}
				recips = append(recips, d)
			}
			rows.Close()
		} else {
			for _, r := range it.Recipients {
				if r != it.SenderID {
					recips = append(recips, r)
				}
			}
		}
		for _, d := range recips {
			if _, err := tx.ExecContext(ctx, `INSERT OR IGNORE INTO deliveries(item_id, device_id) VALUES(?,?)`, id, d); err != nil {
				return err
			}
		}
		return nil
	})
	return res, err
}

// Ack marks the item as received by the calling device.
func (s *Store) Ack(ctx context.Context, p Principal, id string) error {
	res, err := s.DB.ExecContext(ctx, `UPDATE deliveries SET acked_at=coalesce(acked_at, ?) WHERE item_id=? AND device_id=?
		AND EXISTS (SELECT 1 FROM items WHERE item_id=? AND space_id=? AND state=?)`, s.now(), id, p.DeviceID, id, p.SpaceID, StateCommitted)
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return ErrNotFound
	}
	return nil
}

// releaseAndDelete drops chunk rows, releases quota and either tombstones or removes the item.
func releaseAndDelete(ctx context.Context, tx *sql.Tx, it *Item, hard bool, now int64) error {
	if it.State != StateDeleted {
		if _, err := tx.ExecContext(ctx, `UPDATE spaces SET used_bytes=max(0, used_bytes-?) WHERE space_id=?`, it.Charged, it.SpaceID); err != nil {
			return err
		}
	}
	if hard {
		_, err := tx.ExecContext(ctx, `DELETE FROM items WHERE item_id=?`, it.ID)
		return err
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM chunks WHERE item_id=?`, it.ID); err != nil {
		return err
	}
	exp := now
	if it.ExpiresAt != nil {
		exp = *it.ExpiresAt
	}
	_, err := tx.ExecContext(ctx, `UPDATE items SET state=?, meta=NULL, inline_data=NULL, deleted_at=?, expires_at=? WHERE item_id=?`,
		StateDeleted, now, exp, it.ID)
	return err
}

// DeleteItem tombstones an item for everyone ("delete for all").
// Uncommitted items are removed outright. Returns the item (for blob cleanup).
func (s *Store) DeleteItem(ctx context.Context, p Principal, id string) (*Item, error) {
	var out *Item
	err := s.Tx(ctx, func(tx *sql.Tx) error {
		it, err := getItem(ctx, tx, id)
		if err != nil {
			return err
		}
		if !it.CanSee(p) {
			return ErrNotFound
		}
		if it.State == StateDeleted {
			out = it
			return nil
		}
		out = it
		return releaseAndDelete(ctx, tx, it, it.State == StateUploading, s.now())
	})
	return out, err
}

// HardDelete removes an item completely (janitor).
func (s *Store) HardDelete(ctx context.Context, id string) error {
	return s.Tx(ctx, func(tx *sql.Tx) error {
		it, err := getItem(ctx, tx, id)
		if errors.Is(err, ErrNotFound) {
			return nil
		} else if err != nil {
			return err
		}
		return releaseAndDelete(ctx, tx, it, true, s.now())
	})
}

// FeedEntry is an item plus the caller's ack state.
type FeedEntry struct {
	Item  *Item
	Acked bool
}

// Feed returns committed/deleted items with seq > after visible to the device
// (sender or delivery recipient), in seq order.
func (s *Store) Feed(ctx context.Context, p Principal, after int64, limit int) ([]FeedEntry, error) {
	rows, err := s.DB.QueryContext(ctx, `SELECT `+prefixCols("i.")+`, d.acked_at IS NOT NULL
		FROM items i LEFT JOIN deliveries d ON d.item_id=i.item_id AND d.device_id=?
		WHERE i.space_id=? AND i.seq IS NOT NULL AND i.seq>? AND i.state IN (?,?)
		  AND (i.sender_id=? OR d.device_id IS NOT NULL)
		ORDER BY i.seq LIMIT ?`, p.DeviceID, p.SpaceID, after, StateCommitted, StateDeleted, p.DeviceID, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []FeedEntry
	for rows.Next() {
		var acked bool
		it := &Item{}
		var rec string
		var seq, cat, eat, dat sql.NullInt64
		if err := rows.Scan(&it.ID, &it.SpaceID, &it.SenderID, &rec, &it.ChunkSize, &it.ChunkCount, &it.CipherSize, &it.Meta, &it.Inline,
			&it.TTL, &it.Charged, &it.BodyHash, &it.State, &seq, &it.CreatedAt, &cat, &eat, &dat, &acked); err != nil {
			return nil, err
		}
		it.Recipients = decodeRecipients(rec)
		if seq.Valid {
			it.Seq = &seq.Int64
		}
		if cat.Valid {
			it.CommittedAt = &cat.Int64
		}
		if eat.Valid {
			it.ExpiresAt = &eat.Int64
		}
		if dat.Valid {
			it.DeletedAt = &dat.Int64
		}
		out = append(out, FeedEntry{Item: it, Acked: acked})
	}
	return out, rows.Err()
}

func prefixCols(prefix string) string {
	parts := strings.Split(itemCols, ",")
	for i, c := range parts {
		parts[i] = prefix + strings.TrimSpace(c)
	}
	return strings.Join(parts, ", ")
}

// Stats is a summary for the CLI.
type Stats struct {
	Spaces, Devices, Items, Uploading, Committed, Deleted, Chunks int64
	UsedBytes                                                     int64
}

// GetStats returns global counters.
func (s *Store) GetStats(ctx context.Context) (Stats, error) {
	var st Stats
	err := s.DB.QueryRowContext(ctx, `SELECT
		(SELECT count(*) FROM spaces), (SELECT count(*) FROM devices),
		(SELECT count(*) FROM items),
		(SELECT count(*) FROM items WHERE state='uploading'),
		(SELECT count(*) FROM items WHERE state='committed'),
		(SELECT count(*) FROM items WHERE state='deleted'),
		(SELECT count(*) FROM chunks),
		(SELECT coalesce(sum(used_bytes),0) FROM spaces)`).
		Scan(&st.Spaces, &st.Devices, &st.Items, &st.Uploading, &st.Committed, &st.Deleted, &st.Chunks, &st.UsedBytes)
	return st, err
}
