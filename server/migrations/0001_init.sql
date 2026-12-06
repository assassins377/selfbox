-- +goose Up
CREATE TABLE spaces (
    space_id    TEXT PRIMARY KEY,
    created_at  INTEGER NOT NULL,
    next_seq    INTEGER NOT NULL DEFAULT 1,
    used_bytes  INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE devices (
    device_id   TEXT PRIMARY KEY,
    space_id    TEXT NOT NULL REFERENCES spaces(space_id),
    pk          BLOB NOT NULL,
    enc_profile BLOB,
    created_at  INTEGER NOT NULL,
    last_seen   INTEGER NOT NULL,
    revoked_at  INTEGER
);
CREATE INDEX devices_space ON devices(space_id);

CREATE TABLE challenges (
    nonce       TEXT PRIMARY KEY,           -- b64url of 32 random bytes
    device_id   TEXT NOT NULL,
    expires_at  INTEGER NOT NULL
);

CREATE TABLE tokens (
    token_hash  TEXT PRIMARY KEY,           -- hex sha256(token)
    device_id   TEXT NOT NULL REFERENCES devices(device_id),
    space_id    TEXT NOT NULL,
    expires_at  INTEGER NOT NULL
);
CREATE INDEX tokens_device ON tokens(device_id);

CREATE TABLE invites (
    token_hash  TEXT PRIMARY KEY,
    space_id    TEXT NOT NULL,
    created_by  TEXT NOT NULL,
    expires_at  INTEGER NOT NULL,
    used_at     INTEGER
);

CREATE TABLE bootstrap (
    token_hash  TEXT PRIMARY KEY,
    expires_at  INTEGER NOT NULL,
    used_at     INTEGER
);

CREATE TABLE items (
    item_id        TEXT PRIMARY KEY,
    space_id       TEXT NOT NULL REFERENCES spaces(space_id),
    sender_id      TEXT NOT NULL,
    recipients     TEXT NOT NULL,            -- "all" or JSON array of device ids
    chunk_size     INTEGER NOT NULL,
    chunk_count    INTEGER NOT NULL,
    cipher_size    INTEGER NOT NULL,
    meta           BLOB,
    inline_data    BLOB,
    ttl_s          INTEGER NOT NULL,
    charged_bytes  INTEGER NOT NULL,
    body_hash      TEXT NOT NULL,            -- idempotency of POST /items
    state          TEXT NOT NULL,            -- uploading | committed | deleted
    seq            INTEGER,
    created_at     INTEGER NOT NULL,
    committed_at   INTEGER,
    expires_at     INTEGER,
    deleted_at     INTEGER,
    UNIQUE(space_id, seq)
);
CREATE INDEX items_space_seq ON items(space_id, seq);
CREATE INDEX items_state ON items(state, created_at);

CREATE TABLE chunks (
    item_id  TEXT NOT NULL REFERENCES items(item_id) ON DELETE CASCADE,
    n        INTEGER NOT NULL,
    size     INTEGER NOT NULL,
    sha256   TEXT NOT NULL,
    PRIMARY KEY (item_id, n)
);

CREATE TABLE deliveries (
    item_id    TEXT NOT NULL REFERENCES items(item_id) ON DELETE CASCADE,
    device_id  TEXT NOT NULL,
    acked_at   INTEGER,
    PRIMARY KEY (item_id, device_id)
);
CREATE INDEX deliveries_device ON deliveries(device_id);

-- +goose Down
DROP TABLE deliveries;
DROP TABLE chunks;
DROP TABLE items;
DROP TABLE bootstrap;
DROP TABLE invites;
DROP TABLE tokens;
DROP TABLE challenges;
DROP TABLE devices;
DROP TABLE spaces;
