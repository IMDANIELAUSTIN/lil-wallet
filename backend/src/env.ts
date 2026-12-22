import type { UserStatusDurableObject } from "./durable/UserStatusDurableObject";

export interface Env {
  SALT_DB: D1Database;
  MARKETS_KV: KVNamespace;
  USER_STATUS_DO: DurableObjectNamespace<UserStatusDurableObject>;

  // Public Wrangler variables
  IOS_BUNDLE_ID: string;
  ORCHARD_IOS_BUNDLE_ID?: string;
  APPLE_TEAM_ID: string;
  APNS_ENVIRONMENT: string; // "sandbox" | "production"

  // Encrypted Cloudflare Secrets (NEVER stored in Swift iOS bundle)
  CIRCLE_API_KEY?: string;
  CIRCLE_ENTITY_SECRET?: string;
  PAYMASTER_API_KEY?: string;
  OPENSEA_API_KEY?: string;
  INDEXER_API_KEY?: string;
  FINNHUB_API_KEY?: string;
  COINGECKO_API_KEY?: string;
  EVM_RPC_URL_MAINNET?: string;
  EVM_RPC_URL_SEPOLIA?: string;
  EVM_RPC_URL_BASE?: string;
  CIRCLE_WEBHOOK_SECRET?: string;
  EVM_WEBHOOK_SECRET?: string;
  BTC_WEBHOOK_SECRET?: string;
  APNS_KEY_ID?: string;
  APNS_TEAM_ID?: string;
  APNS_PRIVATE_KEY_P8?: string;
  PLAID_CLIENT_ID?: string;
  PLAID_SECRET?: string;
  PLAID_ENV?: string;
  PLAID_REDIRECT_URI?: string;
  MEDAL_MINTER_API_KEY?: string;
}
