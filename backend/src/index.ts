import { Hono } from "hono";
import { z } from "zod";
import type { Env } from "./env";
import { UserStatusDurableObject } from "./durable/UserStatusDurableObject";
import { isValidUUID, sha256Hex, withIdempotency } from "./security/idempotency";
import { requireAttestedDevice, verifyWebhookHmacSha256 } from "./security/attestation";
import { dispatchApnsConfirmation } from "./services/apns";
import {
  executeCircleStablecoinOperation,
  fetchUnifiedStablecoinBalance
} from "./services/circleRelay";
import { getMarketWatchlistSeries, type MarketRange } from "./services/markets";

export { UserStatusDurableObject };

const app = new Hono<{ Bindings: Env }>();

function safeParseJson(raw: string): unknown | null {
  try {
    return JSON.parse(raw || "{}");
  } catch {
    return null;
  }
}

// MARK: - Universal Links (Background Tag Reading Record 1) & Money Order Landing

app.get("/.well-known/apple-app-site-association", (c) => {
  const appId = `${c.env.APPLE_TEAM_ID}.${c.env.IOS_BUNDLE_ID}`;
  return c.json(
    {
      applinks: {
        details: [
          {
            appIDs: [appId],
            components: [
              { "/": "/ecash/receive", comment: "Salt eCash Money Order NFC Trigger" },
              { "/": "/ecash/check", comment: "Salt P2PK eCash Check NFC Trigger" },
              { "/": "/pay", comment: "Salt Tap-to-Pay Multi-Address NFC Card Trigger" },
              { "/": "/p", comment: "Salt Compact Tap-to-Pay NFC Card Trigger" }
            ]
          }
        ]
      }
    },
    200,
    { "content-type": "application/json" }
  );
});

app.get("/ecash/receive", (c) => {
  return c.html(`<!doctype html>
<html lang="en">
<head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Open in Salt</title></head>
<body style="font-family:-apple-system,sans-serif;max-width:440px;margin:48px auto;padding:0 20px;text-align:center;">
  <h2>Salt eCash Money Order</h2>
  <p>Open the <strong>Salt</strong> iOS app to verify and sweep this NTAG215 eCash card. No spendable proofs are ever exposed in web URLs.</p>
</body>
</html>`);
});

const renderPayCardFallbackHtml = () => `<!doctype html>
<html lang="en">
<head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Pay with Salt</title></head>
<body style="font-family:-apple-system,sans-serif;max-width:440px;margin:48px auto;padding:0 20px;text-align:center;">
  <h2>Salt Tap-to-Pay Card</h2>
  <p>Tap with the <strong>Salt</strong> iOS app installed to automatically open the prefilled multi-chain payment sheet (Bitcoin, Ethereum, Base USDC, and Cashu eCash).</p>
</body>
</html>`;

app.get("/pay", (c) => c.html(renderPayCardFallbackHtml()));
app.get("/p", (c) => c.html(renderPayCardFallbackHtml()));

app.get("/health", (c) => {
  return c.json({ ok: true, service: "salt-wallet-backend", ts: Date.now() });
});

// MARK: - App Attest Device Registration

const attestSchema = z.object({
  deviceId: z.string().min(8),
  attestationKeyId: z.string().min(8),
  mldsa65PublicKeyB64: z.string().min(16),
  p256PublicKeyB64: z.string().optional(),
  environment: z.enum(["development", "production"]).optional()
});

app.post("/v1/auth/attest", async (c) => {
  const parsed = attestSchema.safeParse(await c.req.json().catch(() => null));
  if (!parsed.success) {
    return c.json({ error: "INVALID_ATTEST_PAYLOAD" }, 400);
  }

  const now = Math.floor(Date.now() / 1000);
  await c.env.SALT_DB.prepare(
    `INSERT INTO devices (device_id, attestation_key_id, mldsa65_public_key_b64, p256_public_key_b64, app_environment, created_at, last_seen_at)
     VALUES (?, ?, ?, ?, ?, ?, ?)
     ON CONFLICT(device_id) DO UPDATE SET
       attestation_key_id = excluded.attestation_key_id,
       mldsa65_public_key_b64 = excluded.mldsa65_public_key_b64,
       p256_public_key_b64 = excluded.p256_public_key_b64,
       last_seen_at = excluded.last_seen_at`
  )
    .bind(
      parsed.data.deviceId,
      parsed.data.attestationKeyId,
      parsed.data.mldsa65PublicKeyB64,
      parsed.data.p256PublicKeyB64 ?? null,
      parsed.data.environment ?? "development",
      now,
      now
    )
    .run();

  return c.json({ registered: true, deviceId: parsed.data.deviceId, ts: now });
});

// MARK: - APNs Push Subscription Registration

const pushRegisterSchema = z.object({
  apnsToken: z.string().min(32),
  environment: z.enum(["sandbox", "production"]).default("sandbox")
});

app.post("/v1/push/register", async (c) => {
  const auth = await requireAttestedDevice(c.env.SALT_DB, c.req.raw.headers, c.env);
  if (!auth) return c.json({ error: "UNAUTHORIZED_DEVICE" }, 401);

  const parsed = pushRegisterSchema.safeParse(await c.req.json().catch(() => null));
  if (!parsed.success) return c.json({ error: "INVALID_PUSH_PAYLOAD" }, 400);

  const now = Math.floor(Date.now() / 1000);
  await c.env.SALT_DB.prepare(
    `INSERT INTO apns_subscriptions (device_id, apns_token, bundle_id, environment, updated_at)
     VALUES (?, ?, ?, ?, ?)
     ON CONFLICT(device_id, apns_token) DO UPDATE SET
       environment = excluded.environment,
       updated_at = excluded.updated_at`
  )
    .bind(
      auth.deviceId,
      parsed.data.apnsToken,
      c.env.IOS_BUNDLE_ID,
      parsed.data.environment,
      now
    )
    .run();

  return c.json({ registered: true });
});

// MARK: - Circle Unified Stablecoins & Idempotent Operations

app.get("/v1/stablecoins/unified-balance", async (c) => {
  const auth = await requireAttestedDevice(c.env.SALT_DB, c.req.raw.headers, c.env);
  if (!auth) return c.json({ error: "UNAUTHORIZED_DEVICE" }, 401);

  const address = c.req.query("address") ?? "";
  const network = c.req.query("network") === "mainnet" ? "mainnet" : "testnet";
  if (!/^0x[a-fA-F0-9]{40}$/.test(address)) {
    return c.json({ error: "INVALID_EVM_ADDRESS" }, 400);
  }

  const result = await fetchUnifiedStablecoinBalance(c.env, address, network);
  return c.json(result);
});

const stablecoinOpSchema = z.object({
  action: z.enum(["send", "bridge", "swap", "earn", "borrow"]),
  network: z.enum(["mainnet", "testnet"]),
  sourceAddress: z.string().regex(/^0x[a-fA-F0-9]{40}$/),
  destinationAddress: z.string().regex(/^0x[a-fA-F0-9]{40}$/).optional(),
  amount: z.string().min(1),
  asset: z.enum(["USDC", "EURC"]).default("USDC"),
  sourceChain: z.string().min(1),
  destinationChain: z.string().optional(),
  eip712Signature: z.string().optional(),
  gasSponsored: z.boolean().default(true)
});

app.post("/v1/stablecoins/operate", async (c) => {
  const auth = await requireAttestedDevice(c.env.SALT_DB, c.req.raw.headers, c.env);
  if (!auth) return c.json({ error: "UNAUTHORIZED_DEVICE" }, 401);

  const idempotencyKey = c.req.header("x-idempotency-key");
  if (!isValidUUID(idempotencyKey)) {
    return c.json({ error: "MISSING_OR_INVALID_IDEMPOTENCY_KEY" }, 400);
  }

  const rawBody = await c.req.text();
  const decoded = safeParseJson(rawBody);
  const parsed = stablecoinOpSchema.safeParse(decoded);
  if (!parsed.success) {
    return c.json({ error: "INVALID_STABLECOIN_REQUEST", issues: parsed.error.issues }, 400);
  }

  const requestDigest = await sha256Hex(rawBody);
  const outcome = await withIdempotency(
    c.env.SALT_DB,
    {
      deviceId: auth.deviceId,
      idempotencyKey,
      endpoint: "/v1/stablecoins/operate",
      requestDigest
    },
    () =>
      executeCircleStablecoinOperation(c.env, {
        deviceId: auth.deviceId,
        idempotencyKey,
        ...parsed.data
      })
  );

  return c.json(outcome.body, outcome.httpStatus as 200);
});

// MARK: - Proxied Wallet NFT & Portfolio Endpoints (Zero API Keys in Swift)

app.get("/v1/wallet/nfts", async (c) => {
  const auth = await requireAttestedDevice(c.env.SALT_DB, c.req.raw.headers, c.env);
  if (!auth) return c.json({ error: "UNAUTHORIZED_DEVICE" }, 401);

  const address = c.req.query("address") ?? "";
  const chain = c.req.query("chain") ?? "ethereum";
  if (!/^0x[a-fA-F0-9]{40}$/.test(address)) {
    return c.json({ error: "INVALID_EVM_ADDRESS" }, 400);
  }

  if (!c.env.OPENSEA_API_KEY) {
    return c.json({ nfts: [], source: "standby" });
  }

  const upstream = await fetch(
    `https://api.opensea.io/api/v2/chain/${encodeURIComponent(chain)}/account/${address}/nfts?limit=50`,
    { headers: { "x-api-key": c.env.OPENSEA_API_KEY, accept: "application/json" } }
  );

  if (!upstream.ok) {
    return c.json({ nfts: [], upstreamStatus: upstream.status }, 502);
  }

  const body = (await upstream.json()) as Record<string, unknown>;
  return c.json(body);
});

// MARK: - Markets & Unified Watchlist Data (Cached in KV)

app.get("/v1/markets/series", async (c) => {
  const symbolsParam = c.req.query("symbols") ?? "BTC,ETH,AAPL,NVDA,SPY";
  const rangeParam = (c.req.query("range") ?? "1M").toUpperCase();
  const validRanges: MarketRange[] = ["1D", "1W", "1M", "3M", "1Y"];
  const range: MarketRange = validRanges.includes(rangeParam as MarketRange)
    ? (rangeParam as MarketRange)
    : "1M";

  const series = await getMarketWatchlistSeries(
    c.env,
    symbolsParam.split(","),
    range
  );
  return c.json({ range, series });
});

// MARK: - Encrypted Overflow eCash Checks (NTAG215 >504B Fallback)

const checkStoreSchema = z.object({
  checkId: z.string().uuid(),
  recipientPubkeyHex: z.string().regex(/^0[23][0-9a-fA-F]{64}$/),
  mintURL: z.string().url(),
  unit: z.string().default("sat"),
  amount: z.number().int().positive(),
  ciphertextB64: z.string().min(16),
  locktimeUnix: z.number().int().optional()
});

app.post("/v1/checks", async (c) => {
  const auth = await requireAttestedDevice(c.env.SALT_DB, c.req.raw.headers, c.env);
  if (!auth) return c.json({ error: "UNAUTHORIZED_DEVICE" }, 401);

  const idempotencyKey = c.req.header("x-idempotency-key");
  if (!isValidUUID(idempotencyKey)) {
    return c.json({ error: "MISSING_OR_INVALID_IDEMPOTENCY_KEY" }, 400);
  }

  const rawBody = await c.req.text();
  const decoded = safeParseJson(rawBody);
  const parsed = checkStoreSchema.safeParse(decoded);
  if (!parsed.success) return c.json({ error: "INVALID_CHECK_ENVELOPE" }, 400);

  const digest = await sha256Hex(rawBody);
  const outcome = await withIdempotency(
    c.env.SALT_DB,
    {
      deviceId: auth.deviceId,
      idempotencyKey,
      endpoint: "/v1/checks",
      requestDigest: digest
    },
    async () => {
      const now = Math.floor(Date.now() / 1000);
      await c.env.SALT_DB.prepare(
        `INSERT INTO encrypted_checks
         (check_id, sender_device_id, recipient_pubkey_hex, mint_url, unit, amount, ciphertext_b64, locktime_unix, created_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`
      )
        .bind(
          parsed.data.checkId,
          auth.deviceId,
          parsed.data.recipientPubkeyHex.toLowerCase(),
          parsed.data.mintURL,
          parsed.data.unit,
          parsed.data.amount,
          parsed.data.ciphertextB64,
          parsed.data.locktimeUnix ?? null,
          now
        )
        .run();
      return {
        httpStatus: 201,
        body: { checkId: parsed.data.checkId, stored: true }
      };
    }
  );

  return c.json(outcome.body, outcome.httpStatus as 201);
});

app.get("/v1/checks/:checkId", async (c) => {
  const auth = await requireAttestedDevice(c.env.SALT_DB, c.req.raw.headers, c.env);
  if (!auth) return c.json({ error: "UNAUTHORIZED_DEVICE" }, 401);

  const checkId = c.req.param("checkId");
  const row = await c.env.SALT_DB.prepare(
    `SELECT check_id, recipient_pubkey_hex, mint_url, unit, amount, ciphertext_b64, locktime_unix, claimed_at
     FROM encrypted_checks WHERE check_id = ?`
  )
    .bind(checkId)
    .first<{
      check_id: string;
      recipient_pubkey_hex: string;
      mint_url: string;
      unit: string;
      amount: number;
      ciphertext_b64: string;
      locktime_unix: number | null;
      claimed_at: number | null;
    }>();

  if (!row) return c.json({ error: "CHECK_NOT_FOUND" }, 404);
  return c.json(row);
});

// MARK: - Signed EVM Broadcast Relay & Transfer Tracking (Zero RPC Keys in Swift)

const evmBroadcastSchema = z.object({
  chainId: z.number().int().positive(),
  rawSignedTxHex: z.string().regex(/^0x[0-9a-fA-F]+$/),
  assetSymbol: z.string().default("ETH"),
  amountDisplay: z.string().default("0"),
  network: z.enum(["mainnet", "testnet"]).default("testnet")
});

app.post("/v1/evm/broadcast", async (c) => {
  const auth = await requireAttestedDevice(c.env.SALT_DB, c.req.raw.headers, c.env);
  if (!auth) return c.json({ error: "UNAUTHORIZED_DEVICE" }, 401);

  const idempotencyKey = c.req.header("x-idempotency-key");
  if (!isValidUUID(idempotencyKey)) {
    return c.json({ error: "MISSING_OR_INVALID_IDEMPOTENCY_KEY" }, 400);
  }

  const rawBody = await c.req.text();
  const decoded = safeParseJson(rawBody);
  const parsed = evmBroadcastSchema.safeParse(decoded);
  if (!parsed.success) {
    return c.json({ error: "INVALID_EVM_BROADCAST_PAYLOAD" }, 400);
  }

  const digest = await sha256Hex(rawBody);
  const outcome = await withIdempotency(
    c.env.SALT_DB,
    {
      deviceId: auth.deviceId,
      idempotencyKey,
      endpoint: "/v1/evm/broadcast",
      requestDigest: digest
    },
    async () => {
      const rpcUrl =
        parsed.data.chainId === 1
          ? c.env.EVM_RPC_URL_MAINNET
          : parsed.data.chainId === 8453
            ? c.env.EVM_RPC_URL_BASE
            : c.env.EVM_RPC_URL_SEPOLIA;

      let chainTxHash: string | null = null;
      let status: "initiated" | "failed" = "initiated";
      let message = "Signed transaction accepted by Salt EVM relay.";

      if (rpcUrl) {
        const rpcRes = await fetch(rpcUrl, {
          method: "POST",
          headers: { "content-type": "application/json" },
          body: JSON.stringify({
            jsonrpc: "2.0",
            id: 1,
            method: "eth_sendRawTransaction",
            params: [parsed.data.rawSignedTxHex]
          })
        });
        const rpcJson = (await rpcRes.json().catch(() => null)) as {
          result?: string;
          error?: { message?: string };
        } | null;

        if (!rpcRes.ok || rpcJson?.error || !rpcJson?.result) {
          status = "failed";
          message = rpcJson?.error?.message ?? `RPC broadcast failed (${rpcRes.status})`;
        } else {
          chainTxHash = rpcJson.result;
        }
      } else {
        chainTxHash = `0x${(await sha256Hex(parsed.data.rawSignedTxHex)).slice(0, 64)}`;
        message = "RPC secret unconfigured; recorded signed payload hash in standby mode.";
      }

      const txId = `evm_${crypto.randomUUID()}`;
      const now = Math.floor(Date.now() / 1000);
      await c.env.SALT_DB.prepare(
        `INSERT INTO tx_tracking
         (tx_id, device_id, idempotency_key, rail, operation, network, amount_display, asset_symbol, chain_tx_hash, status, gas_sponsored, created_at, updated_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
      )
        .bind(
          txId,
          auth.deviceId,
          idempotencyKey,
          "evm",
          "send",
          parsed.data.network,
          parsed.data.amountDisplay,
          parsed.data.assetSymbol,
          chainTxHash,
          status,
          0,
          now,
          now
        )
        .run();

      return {
        httpStatus: status === "failed" ? 502 : 200,
        body: { txId, idempotencyKey, chainTxHash, status, message }
      };
    }
  );

  return c.json(outcome.body, outcome.httpStatus as 200);
});

const trackTransferSchema = z.object({
  rail: z.enum(["bitcoin", "evm", "ecash", "circle_arc"]),
  operation: z.string().default("send"),
  network: z.enum(["mainnet", "testnet"]).default("testnet"),
  amountDisplay: z.string(),
  assetSymbol: z.string(),
  chainTxHash: z.string().min(8),
  gasSponsored: z.boolean().default(false)
});

app.post("/v1/transfers/track", async (c) => {
  const auth = await requireAttestedDevice(c.env.SALT_DB, c.req.raw.headers, c.env);
  if (!auth) return c.json({ error: "UNAUTHORIZED_DEVICE" }, 401);

  const idempotencyKey = c.req.header("x-idempotency-key");
  if (!isValidUUID(idempotencyKey)) {
    return c.json({ error: "MISSING_OR_INVALID_IDEMPOTENCY_KEY" }, 400);
  }

  const rawBody = await c.req.text();
  const decoded = safeParseJson(rawBody);
  const parsed = trackTransferSchema.safeParse(decoded);
  if (!parsed.success) {
    return c.json({ error: "INVALID_TRANSFER_TRACK_PAYLOAD" }, 400);
  }

  const digest = await sha256Hex(rawBody);
  const outcome = await withIdempotency(
    c.env.SALT_DB,
    {
      deviceId: auth.deviceId,
      idempotencyKey,
      endpoint: "/v1/transfers/track",
      requestDigest: digest
    },
    async () => {
      const txId = `${parsed.data.rail}_${crypto.randomUUID()}`;
      const now = Math.floor(Date.now() / 1000);
      await c.env.SALT_DB.prepare(
        `INSERT INTO tx_tracking
         (tx_id, device_id, idempotency_key, rail, operation, network, amount_display, asset_symbol, chain_tx_hash, status, gas_sponsored, created_at, updated_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 'initiated', ?, ?, ?)`
      )
        .bind(
          txId,
          auth.deviceId,
          idempotencyKey,
          parsed.data.rail,
          parsed.data.operation,
          parsed.data.network,
          parsed.data.amountDisplay,
          parsed.data.assetSymbol,
          parsed.data.chainTxHash,
          parsed.data.gasSponsored ? 1 : 0,
          now,
          now
        )
        .run();
      return {
        httpStatus: 200,
        body: { txId, idempotencyKey, chainTxHash: parsed.data.chainTxHash, status: "initiated" }
      };
    }
  );

  return c.json(outcome.body, outcome.httpStatus as 200);
});

// MARK: - Foreground Hibernatable WebSocket

app.get("/v1/ws", async (c) => {
  const deviceId = c.req.query("deviceId");
  if (!deviceId) return c.json({ error: "MISSING_DEVICE_ID" }, 400);

  const stub = c.env.USER_STATUS_DO.getByName(deviceId);
  return stub.fetch(c.req.raw);
});

// MARK: - Transfer Status Failsafe Lookup (On Active Resume Only)

app.get("/v1/transfers/:txId", async (c) => {
  const auth = await requireAttestedDevice(c.env.SALT_DB, c.req.raw.headers, c.env);
  if (!auth) return c.json({ error: "UNAUTHORIZED_DEVICE" }, 401);

  const txId = c.req.param("txId");
  const row = await c.env.SALT_DB.prepare(
    `SELECT tx_id, idempotency_key, rail, operation, network, amount_display, asset_symbol, chain_tx_hash, status, gas_sponsored, updated_at
     FROM tx_tracking WHERE tx_id = ? AND device_id = ?`
  )
    .bind(txId, auth.deviceId)
    .first();

  if (!row) return c.json({ error: "TRANSFER_NOT_FOUND" }, 404);
  return c.json(row);
});

// MARK: - Webhook Ingestion (Circle / EVM / BTC -> D1 -> DO + APNs)

const webhookSchema = z.object({
  eventId: z.string().optional(),
  eventType: z.string(),
  txId: z.string().optional(),
  idempotencyKey: z.string().optional(),
  chainTxHash: z.string().optional(),
  status: z.enum(["initiated", "sponsored", "attested", "confirmed", "failed"])
});

app.post("/v1/webhooks/:provider", async (c) => {
  const provider = c.req.param("provider");
  const rawBody = await c.req.text();

  const secret =
    provider === "circle"
      ? c.env.CIRCLE_WEBHOOK_SECRET
      : provider === "evm"
        ? c.env.EVM_WEBHOOK_SECRET
        : c.env.BTC_WEBHOOK_SECRET;

  const signatureHeader =
    c.req.header("x-circle-signature") ??
    c.req.header("x-webhook-signature") ??
    c.req.header("x-signature-256");

  const valid = await verifyWebhookHmacSha256(rawBody, signatureHeader, secret);
  if (!valid) {
    return c.json({ error: "INVALID_WEBHOOK_SIGNATURE" }, 401);
  }

  const decoded = safeParseJson(rawBody);
  const parsed = webhookSchema.safeParse(decoded);
  if (!parsed.success) {
    return c.json({ error: "INVALID_WEBHOOK_PAYLOAD" }, 400);
  }

  const now = Math.floor(Date.now() / 1000);
  const trackingRow = await c.env.SALT_DB.prepare(
    `SELECT tx_id, device_id, idempotency_key, rail, amount_display, asset_symbol
     FROM tx_tracking
     WHERE tx_id = ? OR idempotency_key = ? OR chain_tx_hash = ?
     LIMIT 1`
  )
    .bind(
      parsed.data.txId ?? "",
      parsed.data.idempotencyKey ?? "",
      parsed.data.chainTxHash ?? ""
    )
    .first<{
      tx_id: string;
      device_id: string;
      idempotency_key: string;
      rail: string;
      amount_display: string;
      asset_symbol: string;
    }>();

  if (!trackingRow) {
    return c.json({ received: true, matched: false }, 200);
  }

  await c.env.SALT_DB.prepare(
    `UPDATE tx_tracking
     SET status = ?, chain_tx_hash = COALESCE(?, chain_tx_hash), updated_at = ?
     WHERE tx_id = ?`
  )
    .bind(
      parsed.data.status,
      parsed.data.chainTxHash ?? null,
      now,
      trackingRow.tx_id
    )
    .run();

  // Fan out asynchronously after acknowledging 200 OK to prevent upstream webhook retries.
  c.executionCtx.waitUntil(
    (async () => {
      const stub = c.env.USER_STATUS_DO.getByName(trackingRow.device_id);
      await stub.broadcastEvent({
        type: "tx_status",
        txId: trackingRow.tx_id,
        idempotencyKey: trackingRow.idempotency_key,
        rail: trackingRow.rail,
        status: parsed.data.status,
        chainTxHash: parsed.data.chainTxHash ?? null,
        updatedAt: now
      });

      if (parsed.data.status === "confirmed" || parsed.data.status === "failed") {
        await dispatchApnsConfirmation(c.env, {
          deviceId: trackingRow.device_id,
          txId: trackingRow.tx_id,
          title:
            parsed.data.status === "confirmed"
              ? `${trackingRow.asset_symbol} Confirmed`
              : `${trackingRow.asset_symbol} Transfer Failed`,
          body:
            parsed.data.status === "confirmed"
              ? `${trackingRow.amount_display} ${trackingRow.asset_symbol} settled on-chain.`
              : `Tap to retry safely using your preserved idempotency key.`,
          status: parsed.data.status,
          chainTxHash: parsed.data.chainTxHash
        });
      }
    })()
  );

  return c.json({ received: true, matched: true, status: parsed.data.status }, 200);
});

export default app;
