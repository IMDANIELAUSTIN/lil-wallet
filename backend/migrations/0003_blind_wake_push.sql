-- Zero-knowledge blind DM wake handles for Salt & Orchard (OrchardMesh 2.0)
-- Stores only SHA-256 hashed wake IDs and auth secret digests; never stores
-- message bodies, conversation history, Nostr/Signal keys, or wallet credentials.

CREATE TABLE IF NOT EXISTS wake_handles (
  wake_id_hash TEXT PRIMARY KEY,
  secret_digest_hex TEXT NOT NULL,
  app_namespace TEXT NOT NULL DEFAULT 'salt' CHECK (app_namespace IN ('salt', 'orchard')),
  bundle_id TEXT NOT NULL,
  apns_token TEXT NOT NULL,
  environment TEXT NOT NULL DEFAULT 'production' CHECK (environment IN ('sandbox', 'production')),
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  revoked_at INTEGER
);

CREATE INDEX IF NOT EXISTS idx_wake_handles_expires ON wake_handles (expires_at);
