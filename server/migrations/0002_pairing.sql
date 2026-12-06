-- +goose Up
-- Reverse pairing mailbox (docs/protocol.md §2.2): short-lived, opaque blobs.
-- Additive only: existing spaces, devices, items and tokens are untouched.
CREATE TABLE pair_requests (
    rid          TEXT PRIMARY KEY,           -- 6 chars Crockford base32, lowercase
    req          BLOB NOT NULL,              -- ciphertext from the new device
    resp         BLOB,                       -- ciphertext from the existing device
    created_at   INTEGER NOT NULL,
    expires_at   INTEGER NOT NULL,
    delivered_at INTEGER
);
CREATE INDEX pair_requests_exp ON pair_requests(expires_at);

-- +goose Down
DROP TABLE pair_requests;
