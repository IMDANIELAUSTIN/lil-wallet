-- Salt Wallet D1 Migration 0002: Plaid Traditional Finance Items & NFT Medal Mints
-- Plaid access_token values remain strictly server-side in D1 and are NEVER returned to iOS clients.

CREATE TABLE IF NOT EXISTS plaid_items (
  item_id TEXT PRIMARY KEY,
  device_id TEXT NOT NULL,
  institution_id TEXT,
  institution_name TEXT NOT NULL,
  access_token TEXT NOT NULL,
  environment TEXT NOT NULL DEFAULT 'sandbox',
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_plaid_items_device
  ON plaid_items (device_id, updated_at DESC);

CREATE TABLE IF NOT EXISTS medal_mints (
  mint_id TEXT PRIMARY KEY,
  device_id TEXT NOT NULL,
  idempotency_key TEXT NOT NULL,
  medal_definition_id TEXT NOT NULL,
  wallet_address TEXT NOT NULL,
  network TEXT NOT NULL,
  metadata_digest TEXT NOT NULL,
  chain_tx_hash TEXT,
  status TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_medal_mints_device
  ON medal_mints (device_id, created_at DESC);
