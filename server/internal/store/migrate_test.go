package store_test

import (
	"context"
	"database/sql"
	"path/filepath"
	"testing"

	"github.com/pressly/goose/v3"
	_ "modernc.org/sqlite"

	"github.com/assassins377/selfbox/server/internal/store"
	"github.com/assassins377/selfbox/server/migrations"
)

// A relay that already holds data at schema 0001 must upgrade in place.
func TestUpgradeKeepsExistingData(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	db, err := sql.Open("sqlite", "file:"+filepath.Join(dir, "relay.sqlite")+"?_pragma=foreign_keys(1)")
	if err != nil {
		t.Fatal(err)
	}
	prov, err := goose.NewProvider(goose.DialectSQLite3, db, migrations.FS)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := prov.UpTo(ctx, 1); err != nil {
		t.Fatal(err)
	}
	for _, q := range []string{
		`INSERT INTO spaces(space_id, created_at, next_seq, used_bytes) VALUES('aa', 1, 7, 99)`,
		`INSERT INTO devices(device_id, space_id, pk, created_at, last_seen) VALUES('dd', 'aa', x'01', 1, 1)`,
		`INSERT INTO invites(token_hash, space_id, created_by, expires_at) VALUES('h', 'aa', 'dd', 5)`,
	} {
		if _, err := db.Exec(q); err != nil {
			t.Fatal(err)
		}
	}
	db.Close()

	st, err := store.Open(ctx, dir)
	if err != nil {
		t.Fatalf("upgrade: %v", err)
	}
	defer st.Close()
	var seq, used, devs, inv, pairs int
	if err := st.DB.QueryRow(`SELECT next_seq, used_bytes FROM spaces WHERE space_id='aa'`).Scan(&seq, &used); err != nil || seq != 7 || used != 99 {
		t.Fatalf("space lost: %d %d %v", seq, used, err)
	}
	st.DB.QueryRow(`SELECT count(*) FROM devices`).Scan(&devs)
	st.DB.QueryRow(`SELECT count(*) FROM invites`).Scan(&inv)
	if err := st.DB.QueryRow(`SELECT count(*) FROM pair_requests`).Scan(&pairs); err != nil {
		t.Fatalf("pair_requests missing: %v", err)
	}
	if devs != 1 || inv != 1 || pairs != 0 {
		t.Fatalf("devs=%d inv=%d pairs=%d", devs, inv, pairs)
	}
	// reopening is a no-op
	st.Close()
	st2, err := store.Open(ctx, dir)
	if err != nil {
		t.Fatal(err)
	}
	st2.Close()
}
