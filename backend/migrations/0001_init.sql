-- Salt Wallet D1 Schema
-- Enforces strict per-device UUID idempotency, webhook-driven confirmation tracking,
-- APNs token hygiene, and E2EE encrypted eCash overflow check envelopes.

CREATE TABLE IF NOT EXISTS devices (
  device_id TEXT PRIMARY KEY,
  attestation_key_id TEXT NOT NULL,
  mldsa65_public_key_b64 TEXT NOT NULL,
  p256_public_key_b64 TEXT,
  app_environment TEXT NOT NULL DEFAULT 'development',
  created_at INTEGER NOT NULL,
  last_seen_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS idempotency_records (
  device_id TEXT NOT NULL,
  idempotency_key TEXT NOT NULL,
  endpoint TEXT NOT NULL,
  request_digest TEXT NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('IN_PROGRESS', 'COMPLETED', 'FAILED')),
  http_status INTEGER,
  response_json TEXT,
  tx_id TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (device_id, idempotency_key)
);

CREATE INDEX IF NOT EXISTS idx_idempotency_created_at
  ON idempotency_records (created_at);

CREATE TABLE IF NOT EXISTS tx_tracking (
  tx_id TEXT PRIMARY KEY,
  device_id TEXT NOT NULL,
  idempotency_key TEXT NOT NULL,
  rail TEXT NOT NULL, -- 'circle_arc' | 'ethereum' | 'bitcoin' | 'cashu'
  operation TEXT NOT NULL, -- 'send' | 'bridge' | 'swap' | 'earn' | 'borrow' | 'wallet_create'
  network TEXT NOT NULL, -- 'mainnet' | 'testnet'
  amount_display TEXT NOT NULL,
  asset_symbol TEXT NOT NULL,
  chain_tx_hash TEXT,
  watch_address TEXT,
  status TEXT NOT NULL, -- 'initiated' | 'sponsored' | 'attested' | 'confirmed' | 'failed'
  gas_sponsored INTEGER NOT NULL DEFAULT 0,
  updated_at INTEGER NOT NULL,
  created_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_tx_tracking_device
  ON tx_tracking (device_id, updated_at DESC);

CREATE INDEX IF NOT EXISTS idx_tx_tracking_address
  ON tx_tracking (watch_address);

CREATE INDEX IF NOT EXISTS idx_tx_tracking_hash
  ON tx_tracking (chain_tx_hash);

CREATE TABLE IF NOT EXISTS apns_subscriptions (
  device_id TEXT NOT NULL,
  apns_token TEXT NOT NULL,
  bundle_id TEXT NOT NULL,
  environment TEXT NOT NULL DEFAULT 'sandbox',
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (device_id, apns_token)
);

-- Encrypted eCash Check mailbox when multi-proof P2PK payloads exceed NTAG215's 504B physical ceiling.
-- Ciphertext is E2EE sealed by the sender to the recipient TrustedContact key; server cannot decrypt proofs.
CREATE TABLE IF NOT EXISTS encrypted_checks (
  check_id TEXT PRIMARY KEY,
  sender_device_id TEXT NOT NULL,
  recipient_pubkey_hex TEXT NOT NULL,
  mint_url TEXT NOT NULL,
  unit TEXT NOT NULL DEFAULT 'sat',
  amount INTEGER NOT NULL,
  ciphertext_b64 TEXT NOT NULL,
  locktime_unix INTEGER,
  claimed_at INTEGER,
  created_at INTEGER NOT NULL
);
