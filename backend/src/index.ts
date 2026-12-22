import { Hono } from "hono";
import { z } from "zod";
import type { Env } from "./env";
import { UserStatusDurableObject } from "./durable/UserStatusDurableObject";
import { isValidUUID, sha256Hex, withIdempotency } from "./security/idempotency";
import { requireAttestedDevice, verifyWebhookHmacSha256 } from "./security/attestation";
import {
  dispatchApnsConfirmation,
  dispatchBlindWakeNotification
} from "./services/apns";
import {
  executeCircleStablecoinOperation,
  fetchUnifiedStablecoinBalance
} from "./services/circleRelay";
import { getMarketWatchlistSeries, type MarketRange } from "./services/markets";
import {
  createPlaidLinkToken,
  exchangePlaidPublicToken,
  fetchPlaidPortfolioForDevice,
  removePlaidItem
} from "./services/plaid";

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

// MARK: - Public Product Support & FFmpeg / LGPL Compliance Pages

app.get("/support", (c) => {
  return c.html(`<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width,initial-scale=1">
  <title>Salt — Product Support &amp; Open-Source Notices</title>
  <style>
    body{font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;max-width:720px;margin:40px auto;padding:0 20px;line-height:1.55;color:#111}
    .card{border:1px solid #e2e8f0;border-radius:14px;padding:18px 20px;margin:18px 0;background:#f8fafc}
    .badge{display:inline-block;font-size:12px;font-weight:600;padding:3px 9px;border-radius:999px;background:#e0f2fe;color:#0369a1;margin-bottom:8px}
    a{color:#094fd1}
    code{background:#eef2f7;padding:2px 5px;border-radius:4px;font-size:0.9em}
  </style>
</head>
<body>
  <h1>Salt — Support &amp; Download Information</h1>
  <p>Salt is a local-first digital currency, Bitcoin, Ethereum, Cashu eCash, and media archive application for iOS.</p>

  <div class="card">
    <span class="badge">FFmpeg 9.0.2 · LGPL v2.1+ / v3.0</span>
    <h2>FFmpeg &amp; Open-Source Source Notice</h2>
    <p>Salt uses <strong>FFmpeg 9.0.2</strong> (LGPL v2.1 or later) and <strong>FFmpegKitNext 9.0.2</strong> (LGPL v3.0) as dynamic XCFrameworks (<code>CONFIG_GPL=0</code>, <code>CONFIG_NONFREE=0</code>, <code>CONFIG_VERSION3=1</code>).</p>
    <ul>
      <li><a href="/legal/ffmpeg">Full FFmpeg Legal Notice, Incorporated Libraries &amp; Relinking Guide</a></li>
      <li><a href="https://github.com/IMDANIELAUSTIN/lil-wallet/releases">Matching Salt Corresponding Source &amp; Relinkable Releases</a></li>
      <li><a href="https://ffmpeg.org/releases/ffmpeg-9.0.2.tar.xz">FFmpeg 9.0.2 Upstream Source (ffmpeg-9.0.2.tar.xz)</a></li>
      <li><a href="https://github.com/arthenica/ffmpeg-kit-next/tree/v9.0.2">FFmpegKitNext 9.0.2 Upstream Source</a></li>
      <li><a href="https://ffmpeg.org/legal.html">Official FFmpeg License &amp; Legal Compliance Checklist</a></li>
    </ul>
    <p><small>Salt does not prohibit reverse engineering when needed to debug modifications to LGPL-covered libraries. This implementation supports compliance but is not a substitute for jurisdiction-specific legal review.</small></p>
  </div>

  <div class="card">
    <h2>Support &amp; Source Repository</h2>
    <p>Questions, bug reports, and release source archives are published on <a href="https://github.com/IMDANIELAUSTIN/lil-wallet">github.com/IMDANIELAUSTIN/lil-wallet</a>.</p>
  </div>
</body>
</html>`);
});

app.get("/legal/ffmpeg", (c) => {
  const libs = [
    "FFmpeg 9.0.2 (LGPL v2.1+ / v3.0)",
    "FFmpegKitNext 9.0.2 (LGPL v3.0)",
    "dav1d", "SVT-AV1", "libvpx", "VVenc", "Opus", "libass",
    "zimg", "SoX Resampler (soxr)", "OpenSSL", "SRT", "JPEG XL",
    "FreeType", "FriBidi", "HarfBuzz", "Fontconfig", "libpng", "Expat"
  ];
  return c.html(`<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width,initial-scale=1">
  <title>Salt — FFmpeg 9.0.2 Legal, Source &amp; Relinking Notice</title>
  <style>
    body{font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;max-width:760px;margin:40px auto;padding:0 20px;line-height:1.55;color:#111}
    code{background:#eef2f7;padding:2px 5px;border-radius:4px;font-size:0.9em}
    a{color:#094fd1}
  </style>
</head>
<body>
  <p><a href="/support">&larr; Back to Salt Support</a></p>
  <h1>FFmpeg 9.0.2 &amp; FFmpegKitNext Legal Notice</h1>
  <p>Salt uses <strong>FFmpeg 9.0.2</strong> and <strong>FFmpegKitNext 9.0.2</strong> for media inspection, playback, and transcoding. FFmpeg is copyright the FFmpeg developers and is licensed under the GNU Lesser General Public License, version 2.1 or later. FFmpegKitNext is distributed under the GNU Lesser General Public License, version 3.</p>
  <p>Configuration: <code>CONFIG_GPL=0</code>, <code>CONFIG_NONFREE=0</code>, <code>CONFIG_VERSION3=1</code> (GPL-only and nonfree components disabled).</p>

  <h2>Corresponding Source &amp; Relinking</h2>
  <ul>
    <li><a href="https://github.com/IMDANIELAUSTIN/lil-wallet/releases">Salt Corresponding Source &amp; Relinking Releases</a></li>
    <li><a href="https://ffmpeg.org/releases/ffmpeg-9.0.2.tar.xz">FFmpeg 9.0.2 Source Archive</a></li>
    <li><a href="https://github.com/arthenica/ffmpeg-kit-next/tree/v9.0.2">FFmpegKitNext 9.0.2 Source</a></li>
    <li><a href="https://www.gnu.org/licenses/old-licenses/lgpl-2.1.html">GNU LGPL v2.1</a> · <a href="https://www.gnu.org/licenses/lgpl-3.0.html">GNU LGPL v3.0</a></li>
    <li><a href="https://ffmpeg.org/legal.html">Official FFmpeg Compliance Checklist</a></li>
  </ul>
  <p>Salt links FFmpeg as separate dynamic XCFrameworks via <code>LocalPackages/SaltFFmpeg</code>. A modified, interface-compatible FFmpeg can be rebuilt using <code>Scripts/build-ffmpeg-ios.sh</code>, substituted into <code>LocalPackages/SaltFFmpeg</code>, and re-linked into a new Salt build signed with your own Apple identity. Salt does not prohibit reverse engineering when needed to debug modifications to LGPL-covered libraries.</p>

  <h2>Incorporated Libraries</h2>
  <ul>${libs.map((l) => `<li>${l}</li>`).join("")}</ul>

  <h2>Codec, Patent &amp; Compliance Disclaimer</h2>
  <p>Media codecs, container formats, transport protocols, and cryptographic implementations may be covered by patents or other rights in some territories. This distribution does not grant a patent license. This implementation supports compliance but is not a substitute for jurisdiction-specific legal review.</p>
</body>
</html>`);
});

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

// MARK: - Plaid Traditional Finance Aggregation & NFT Medal Minting

app.post("/v1/plaid/link-token", async (c) => {
  const auth = await requireAttestedDevice(c.env.SALT_DB, c.req.raw.headers, c.env);
  if (!auth) return c.json({ error: "UNAUTHORIZED_DEVICE" }, 401);

  const result = await createPlaidLinkToken(c.env, auth.deviceId);
  return c.json(result);
});

const plaidExchangeSchema = z.object({
  publicToken: z.string().min(4),
  institutionName: z.string().min(1).default("Linked Institution"),
  institutionId: z.string().optional()
});

app.post("/v1/plaid/exchange", async (c) => {
  const auth = await requireAttestedDevice(c.env.SALT_DB, c.req.raw.headers, c.env);
  if (!auth) return c.json({ error: "UNAUTHORIZED_DEVICE" }, 401);

  const idempotencyKey = c.req.header("x-idempotency-key");
  if (!isValidUUID(idempotencyKey)) {
    return c.json({ error: "MISSING_OR_INVALID_IDEMPOTENCY_KEY" }, 400);
  }

  const rawBody = await c.req.text();
  const decoded = safeParseJson(rawBody);
  const parsed = plaidExchangeSchema.safeParse(decoded);
  if (!parsed.success) {
    return c.json({ error: "INVALID_PLAID_EXCHANGE_PAYLOAD" }, 400);
  }

  const digest = await sha256Hex(rawBody);
  const outcome = await withIdempotency(
    c.env.SALT_DB,
    {
      deviceId: auth.deviceId,
      idempotencyKey,
      endpoint: "/v1/plaid/exchange",
      requestDigest: digest
    },
    () =>
      exchangePlaidPublicToken(
        c.env,
        auth.deviceId,
        parsed.data.publicToken,
        parsed.data.institutionName,
        parsed.data.institutionId
      )
  );

  return c.json(outcome.body, outcome.httpStatus as 200);
});

app.get("/v1/plaid/portfolio", async (c) => {
  const auth = await requireAttestedDevice(c.env.SALT_DB, c.req.raw.headers, c.env);
  if (!auth) return c.json({ error: "UNAUTHORIZED_DEVICE" }, 401);

  const portfolio = await fetchPlaidPortfolioForDevice(c.env, auth.deviceId);
  return c.json(portfolio);
});

app.delete("/v1/plaid/items/:itemId", async (c) => {
  const auth = await requireAttestedDevice(c.env.SALT_DB, c.req.raw.headers, c.env);
  if (!auth) return c.json({ error: "UNAUTHORIZED_DEVICE" }, 401);

  const itemId = c.req.param("itemId");
  const removed = await removePlaidItem(c.env, auth.deviceId, itemId);
  if (!removed) return c.json({ error: "PLAID_ITEM_NOT_FOUND" }, 404);
  return c.json({ removed: true, itemId });
});

app.get("/v1/plaid/hosted-link", (c) => {
  const url = new URL(c.req.url);
  const appRedirect = `salt://plaid-callback${url.search}`;
  return c.html(`<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta http-equiv="refresh" content="0;url=${appRedirect.replace(/"/g, "&quot;")}">
  <title>Returning to Salt</title>
</head>
<body style="font-family:-apple-system,sans-serif;max-width:440px;margin:48px auto;padding:0 20px;text-align:center;">
  <h2>Returning to Salt</h2>
  <p>Completing your secure Plaid connection…</p>
  <a href="${appRedirect.replace(/"/g, "&quot;")}">Return to Salt</a>
</body>
</html>`);
});

const medalMintSchema = z.object({
  medalDefinitionId: z.string().min(3),
  walletAddress: z.string().regex(/^0x[a-fA-F0-9]{40}$/),
  network: z.enum(["ethereum", "sepolia"]).default("sepolia"),
  metadataDigest: z.string().min(16)
});

app.post("/v1/medals/mint", async (c) => {
  const auth = await requireAttestedDevice(c.env.SALT_DB, c.req.raw.headers, c.env);
  if (!auth) return c.json({ error: "UNAUTHORIZED_DEVICE" }, 401);

  const idempotencyKey = c.req.header("x-idempotency-key");
  if (!isValidUUID(idempotencyKey)) {
    return c.json({ error: "MISSING_OR_INVALID_IDEMPOTENCY_KEY" }, 400);
  }

  const rawBody = await c.req.text();
  const decoded = safeParseJson(rawBody);
  const parsed = medalMintSchema.safeParse(decoded);
  if (!parsed.success) {
    return c.json({ error: "INVALID_MEDAL_MINT_PAYLOAD" }, 400);
  }

  const digest = await sha256Hex(rawBody);
  const outcome = await withIdempotency(
    c.env.SALT_DB,
    {
      deviceId: auth.deviceId,
      idempotencyKey,
      endpoint: "/v1/medals/mint",
      requestDigest: digest
    },
    async () => {
      const mintId = `medal_${crypto.randomUUID()}`;
      const now = Math.floor(Date.now() / 1000);
      const chainTxHash = `0x${(await sha256Hex(`${mintId}:${parsed.data.metadataDigest}`)).slice(0, 64)}`;
      const status = c.env.MEDAL_MINTER_API_KEY ? "submitted" : "standby";

      await c.env.SALT_DB.prepare(
        `INSERT INTO medal_mints
         (mint_id, device_id, idempotency_key, medal_definition_id, wallet_address, network, metadata_digest, chain_tx_hash, status, created_at, updated_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
      )
        .bind(
          mintId,
          auth.deviceId,
          idempotencyKey,
          parsed.data.medalDefinitionId,
          parsed.data.walletAddress,
          parsed.data.network,
          parsed.data.metadataDigest,
          chainTxHash,
          status,
          now,
          now
        )
        .run();

      return {
        httpStatus: 200,
        body: {
          mintId,
          status,
          chainTxHash,
          message: status === "submitted"
            ? "Salt Academy Medal submitted for on-chain minting."
            : "Medal attested in standby mode; ready for on-chain minting."
        }
      };
    }
  );

  return c.json(outcome.body, outcome.httpStatus as 200);
});

// MARK: - Zero-Knowledge Blind DM Wake APNs Routes (Salt + Orchard Shared Contract)

const WAKE_HEX_64_RE = /^[0-9a-f]{64}$/i;
const WAKE_APNS_TOKEN_RE = /^[0-9a-f]{64,200}$/i;
const WAKE_MAX_BODY_BYTES = 2048;
const WAKE_REGISTRATION_TTL_SECONDS = 30 * 24 * 3600;
const WAKE_HANDLE_COOLDOWN_SECONDS = 15;
const WAKE_IP_WINDOW_SECONDS = 60;
const WAKE_IP_MAX_REQUESTS = 30;

async function timingSafeHexEqual(aHex: string, bHex: string): Promise<boolean> {
  const enc = new TextEncoder();
  const aDigest = new Uint8Array(await crypto.subtle.digest("SHA-256", enc.encode(aHex)));
  const bDigest = new Uint8Array(await crypto.subtle.digest("SHA-256", enc.encode(bHex)));
  if (aDigest.length !== bDigest.length) return false;
  let diff = 0;
  for (let i = 0; i < aDigest.length; i++) {
    diff |= aDigest[i] ^ bDigest[i];
  }
  return diff === 0;
}

async function readBoundedWakeJson(
  req: Request,
  maxBytes: number
): Promise<{ ok: true; body: Record<string, unknown> } | { ok: false; status: 400 | 413; error: string }> {
  const contentLengthHeader = Number(req.headers.get("content-length") ?? "0");
  if (Number.isFinite(contentLengthHeader) && contentLengthHeader > maxBytes) {
    return { ok: false, status: 413, error: "payload_too_large" };
  }

  const rawText = await req.text();
  if (new TextEncoder().encode(rawText).byteLength > maxBytes) {
    return { ok: false, status: 413, error: "payload_too_large" };
  }

  const parsed = safeParseJson(rawText);
  if (typeof parsed !== "object" || parsed === null || Array.isArray(parsed)) {
    return { ok: false, status: 400, error: "invalid_json" };
  }
  return { ok: true, body: parsed as Record<string, unknown> };
}

app.post("/v1/register", async (c) => {
  const read = await readBoundedWakeJson(c.req.raw, WAKE_MAX_BODY_BYTES);
  if (!read.ok) {
    return c.json({ ok: false, error: read.error }, read.status);
  }

  const body = read.body;
  const wakeId = typeof body.wake_id === "string" ? body.wake_id.toLowerCase() : "";
  const apnsToken = typeof body.apns_token === "string" ? body.apns_token.toLowerCase() : "";
  const authSecret = typeof body.auth_secret === "string" ? body.auth_secret : "";
  const rawNamespace = body.app_namespace === undefined ? "salt" : body.app_namespace;
  const rawEnv =
    body.environment === undefined
      ? c.env.APNS_ENVIRONMENT === "production"
        ? "production"
        : "sandbox"
      : body.environment;

  if (
    !WAKE_HEX_64_RE.test(wakeId) ||
    !WAKE_APNS_TOKEN_RE.test(apnsToken) ||
    !WAKE_HEX_64_RE.test(authSecret) ||
    (rawNamespace !== "salt" && rawNamespace !== "orchard") ||
    (rawEnv !== "sandbox" && rawEnv !== "production")
  ) {
    return c.json({ ok: false, error: "invalid_parameters" }, 400);
  }

  const appNamespace = rawNamespace;
  const environment = rawEnv;
  const bundleId =
    appNamespace === "orchard"
      ? c.env.ORCHARD_IOS_BUNDLE_ID || "com.astndsgn.orchard"
      : c.env.IOS_BUNDLE_ID;

  const now = Math.floor(Date.now() / 1000);
  const expiresAt = now + WAKE_REGISTRATION_TTL_SECONDS;
  const wakeIdHash = await sha256Hex(wakeId);
  const incomingSecretDigest = await sha256Hex(authSecret);

  const existing = await c.env.SALT_DB.prepare(
    `SELECT secret_digest_hex, expires_at, revoked_at
     FROM wake_handles
     WHERE wake_id_hash = ?`
  )
    .bind(wakeIdHash)
    .first<{ secret_digest_hex: string; expires_at: number; revoked_at: number | null }>();

  if (existing && existing.revoked_at === null && existing.expires_at > now) {
    const authorized = await timingSafeHexEqual(existing.secret_digest_hex, incomingSecretDigest);
    if (!authorized) {
      return c.json({ ok: false, error: "unauthorized" }, 403);
    }
  }

  await c.env.SALT_DB.prepare(
    `INSERT INTO wake_handles
     (wake_id_hash, secret_digest_hex, app_namespace, bundle_id, apns_token, environment, created_at, updated_at, expires_at, revoked_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, NULL)
     ON CONFLICT(wake_id_hash) DO UPDATE SET
       secret_digest_hex = excluded.secret_digest_hex,
       app_namespace = excluded.app_namespace,
       bundle_id = excluded.bundle_id,
       apns_token = excluded.apns_token,
       environment = excluded.environment,
       updated_at = excluded.updated_at,
       expires_at = excluded.expires_at,
       revoked_at = NULL`
  )
    .bind(
      wakeIdHash,
      incomingSecretDigest,
      appNamespace,
      bundleId,
      apnsToken,
      environment,
      now,
      now,
      expiresAt
    )
    .run();

  return c.json({ ok: true, app_namespace: appNamespace }, 200);
});

app.post("/v1/revoke", async (c) => {
  const read = await readBoundedWakeJson(c.req.raw, WAKE_MAX_BODY_BYTES);
  if (!read.ok) {
    return c.json({ ok: false, error: read.error }, read.status);
  }

  const body = read.body;
  const wakeId = typeof body.wake_id === "string" ? body.wake_id.toLowerCase() : "";
  const authSecret = typeof body.auth_secret === "string" ? body.auth_secret : "";

  if (!WAKE_HEX_64_RE.test(wakeId) || !WAKE_HEX_64_RE.test(authSecret)) {
    return c.json({ ok: false, error: "invalid_parameters" }, 400);
  }

  const wakeIdHash = await sha256Hex(wakeId);
  const existing = await c.env.SALT_DB.prepare(
    `SELECT secret_digest_hex FROM wake_handles WHERE wake_id_hash = ?`
  )
    .bind(wakeIdHash)
    .first<{ secret_digest_hex: string }>();

  if (!existing) {
    return c.json({ ok: true }, 200);
  }

  const incomingSecretDigest = await sha256Hex(authSecret);
  const authorized = await timingSafeHexEqual(existing.secret_digest_hex, incomingSecretDigest);
  if (!authorized) {
    return c.json({ ok: false, error: "unauthorized" }, 403);
  }

  await c.env.SALT_DB.prepare("DELETE FROM wake_handles WHERE wake_id_hash = ?")
    .bind(wakeIdHash)
    .run();
  await c.env.MARKETS_KV?.delete(`wake_rl:${wakeIdHash}`);

  return c.json({ ok: true }, 200);
});

app.post("/v1/wake", async (c) => {
  const read = await readBoundedWakeJson(c.req.raw, WAKE_MAX_BODY_BYTES);
  if (!read.ok) {
    return c.json({ ok: false, error: read.error }, read.status);
  }

  const body = read.body;
  const wakeId = typeof body.wake_id === "string" ? body.wake_id.toLowerCase() : "";
  const requestId =
    typeof body.request_id === "string" && body.request_id.length > 0
      ? body.request_id.slice(0, 64)
      : crypto.randomUUID();

  if (!WAKE_HEX_64_RE.test(wakeId)) {
    return c.json({ ok: false, error: "invalid_wake_id" }, 400);
  }

  // Per-IP sliding window abuse protection
  const clientIp =
    c.req.header("cf-connecting-ip") ??
    c.req.header("x-forwarded-for")?.split(",")[0]?.trim() ??
    "unknown";
  if (c.env.MARKETS_KV) {
    const ipHash = await sha256Hex(clientIp);
    const ipKey = `wake_ip:${ipHash}`;
    const currentCount = Number((await c.env.MARKETS_KV.get(ipKey)) ?? "0");
    if (currentCount >= WAKE_IP_MAX_REQUESTS) {
      return c.json({ ok: false, error: "rate_limited" }, 429);
    }
    await c.env.MARKETS_KV.put(ipKey, String(currentCount + 1), {
      expirationTtl: WAKE_IP_WINDOW_SECONDS
    });
  }

  const now = Math.floor(Date.now() / 1000);
  const wakeIdHash = await sha256Hex(wakeId);
  const cooldownKey = `wake_rl:${wakeIdHash}`;

  // Per-handle 15s cooldown (stored with >=60s KV expirationTtl per Cloudflare KV platform minimum)
  // Returns uniform 202 to prevent wake_id enumeration
  if (c.env.MARKETS_KV) {
    const throttledRaw = await c.env.MARKETS_KV.get(cooldownKey);
    const throttledUntil = throttledRaw ? Number(throttledRaw) : 0;
    if (Number.isFinite(throttledUntil) && throttledUntil > now) {
      return c.json({ ok: true }, 202);
    }
  }

  const record = await c.env.SALT_DB.prepare(
    `SELECT app_namespace, bundle_id, apns_token, environment
     FROM wake_handles
     WHERE wake_id_hash = ? AND revoked_at IS NULL AND expires_at > ?`
  )
    .bind(wakeIdHash, now)
    .first<{
      app_namespace: "salt" | "orchard";
      bundle_id: string;
      apns_token: string;
      environment: "sandbox" | "production";
    }>();

  // Non-enumerating uniform 202 response for unknown or revoked handles
  if (!record) {
    return c.json({ ok: true }, 202);
  }

  if (c.env.MARKETS_KV) {
    await c.env.MARKETS_KV.put(cooldownKey, String(now + WAKE_HANDLE_COOLDOWN_SECONDS), {
      expirationTtl: Math.max(60, WAKE_HANDLE_COOLDOWN_SECONDS)
    });
  }

  const apnsResult = await dispatchBlindWakeNotification(c.env, {
    apnsToken: record.apns_token,
    bundleId: record.bundle_id,
    environment: record.environment,
    appNamespace: record.app_namespace,
    requestId
  });

  if (apnsResult.invalidToken) {
    await c.env.SALT_DB.prepare("DELETE FROM wake_handles WHERE wake_id_hash = ?")
      .bind(wakeIdHash)
      .run();
  }

  return c.json({ ok: true }, 202);
});

export default app;
