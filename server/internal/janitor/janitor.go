// Package janitor removes stale uploads, expired/acked items, expired auth
// records and orphaned blobs (PLAN §7). Run periodically or via `relayd purge`.
package janitor

import (
	"context"
	"time"

	"github.com/rs/zerolog"

	"github.com/assassins377/selfbox/server/internal/blob"
	"github.com/assassins377/selfbox/server/internal/store"
)

// Janitor holds dependencies and thresholds.
type Janitor struct {
	Store       *store.Store
	Blobs       *blob.Store
	UploadStale time.Duration
	AckGrace    time.Duration
	Log         zerolog.Logger
}

// Report summarizes one run.
type Report struct {
	StaleUploads []string `json:"stale_uploads"`
	Expired      []string `json:"expired"`
	FullyAcked   []string `json:"fully_acked"`
	Orphans      []string `json:"orphans"`
	AuthRows     int64    `json:"auth_rows"`
}

// Total returns the number of removed (or removable, in dry-run) items.
func (r Report) Total() int {
	return len(r.StaleUploads) + len(r.Expired) + len(r.FullyAcked) + len(r.Orphans)
}

func (j *Janitor) ids(ctx context.Context, q string, args ...any) ([]string, error) {
	rows, err := j.Store.DB.QueryContext(ctx, q, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []string
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			return nil, err
		}
		out = append(out, id)
	}
	return out, rows.Err()
}

// RunOnce performs one pass. With dryRun nothing is modified.
func (j *Janitor) RunOnce(ctx context.Context, dryRun bool) (Report, error) {
	var r Report
	now := j.Store.Now().Unix()
	var err error
	if r.StaleUploads, err = j.ids(ctx, `SELECT item_id FROM items WHERE state='uploading' AND created_at < ?`, now-int64(j.UploadStale/time.Second)); err != nil {
		return r, err
	}
	if r.Expired, err = j.ids(ctx, `SELECT item_id FROM items WHERE state IN ('committed','deleted') AND expires_at IS NOT NULL AND expires_at < ?`, now); err != nil {
		return r, err
	}
	// Committed items whose every delivery is acked (or that had no recipients),
	// once the last ack (or commit) is older than ACK_GRACE.
	if r.FullyAcked, err = j.ids(ctx, `SELECT i.item_id FROM items i
		WHERE i.state='committed' AND (i.expires_at IS NULL OR i.expires_at >= ?)
		  AND NOT EXISTS (SELECT 1 FROM deliveries d WHERE d.item_id=i.item_id AND d.acked_at IS NULL)
		  AND coalesce((SELECT max(acked_at) FROM deliveries d WHERE d.item_id=i.item_id), i.committed_at) < ?`,
		now, now-int64(j.AckGrace/time.Second)); err != nil {
		return r, err
	}
	// Orphan blob dirs: no item row, or item is a tombstone.
	live := map[string]bool{}
	liveIDs, err := j.ids(ctx, `SELECT item_id FROM items WHERE state IN ('uploading','committed')`)
	if err != nil {
		return r, err
	}
	for _, id := range liveIDs {
		live[id] = true
	}
	doomed := map[string]bool{}
	for _, l := range [][]string{r.StaleUploads, r.Expired, r.FullyAcked} {
		for _, id := range l {
			doomed[id] = true
		}
	}
	type dir struct{ space, item string }
	var orphanDirs []dir
	_ = j.Blobs.Walk(func(space, item string) {
		if !live[item] && !doomed[item] {
			orphanDirs = append(orphanDirs, dir{space, item})
			r.Orphans = append(r.Orphans, space+"/"+item)
		}
	})
	if dryRun {
		var n int64
		_ = j.Store.DB.QueryRowContext(ctx, `SELECT
			(SELECT count(*) FROM tokens WHERE expires_at < ?) +
			(SELECT count(*) FROM challenges WHERE expires_at < ?) +
			(SELECT count(*) FROM invites WHERE expires_at < ?) +
			(SELECT count(*) FROM bootstrap WHERE expires_at < ?) +
			(SELECT count(*) FROM pair_requests WHERE expires_at < ?)`, now, now, now, now, now).Scan(&n)
		r.AuthRows = n
		return r, nil
	}
	for id := range doomed {
		it, err := j.Store.GetItem(ctx, id)
		if err != nil {
			continue
		}
		if err := j.Store.HardDelete(ctx, id); err != nil {
			return r, err
		}
		_ = j.Blobs.RemoveItem(it.SpaceID, it.ID)
	}
	for _, d := range orphanDirs {
		_ = j.Blobs.RemoveItem(d.space, d.item)
	}
	for _, q := range []string{
		`DELETE FROM tokens WHERE expires_at < ?`,
		`DELETE FROM challenges WHERE expires_at < ?`,
		`DELETE FROM invites WHERE expires_at < ?`,
		`DELETE FROM bootstrap WHERE expires_at < ?`,
		`DELETE FROM pair_requests WHERE expires_at < ?`,
	} {
		res, err := j.Store.DB.ExecContext(ctx, q, now)
		if err != nil {
			return r, err
		}
		n, _ := res.RowsAffected()
		r.AuthRows += n
	}
	return r, nil
}

// Loop runs RunOnce every interval until ctx is done.
func (j *Janitor) Loop(ctx context.Context, interval time.Duration) {
	t := time.NewTicker(interval)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
			rep, err := j.RunOnce(ctx, false)
			if err != nil {
				j.Log.Error().Err(err).Msg("janitor run failed")
				continue
			}
			if rep.Total() > 0 || rep.AuthRows > 0 {
				j.Log.Info().Int("stale", len(rep.StaleUploads)).Int("expired", len(rep.Expired)).
					Int("acked", len(rep.FullyAcked)).Int("orphans", len(rep.Orphans)).Int64("auth_rows", rep.AuthRows).Msg("janitor")
			}
		}
	}
}
