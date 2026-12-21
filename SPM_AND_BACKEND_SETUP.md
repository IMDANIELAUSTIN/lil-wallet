# Salt Multi-Chain Wallet, Cashu NTAG215 & Cloudflare Backend Setup Guide

This workspace implements Salt's non-custodial multi-chain client (`/Users/imdanielaustin/Github/Salt-App/main/Salt`) and zero-secret Cloudflare Worker relay (`/Users/imdanielaustin/Github/Salt-App/backend`).

---

## 1. Swift Package Dependencies (Xcode SPM)

The iOS codebase compiles standalone out-of-the-box with graceful `#if canImport(...)` gates and full pure-Swift V4 CBOR (`cashuB`), NTAG215 504B byte budget, Contact Book P2PK verification, Hybrid PQ sealing, and Swift Charts market views enabled.

Add these official Swift packages in **Xcode -> Salt Project -> Package Dependencies (`+`)** to activate live on-device chain signing and mint BDHKE swaps:

| Rail | Repository URL | Minimum Version | Linked Targets | Status |
| --- | --- | --- | --- | --- |
| Bitcoin (`BitcoinDevKit`) | `https://github.com/bitcoindevkit/bdk-swift` | `3.2.0` | `Salt`, `SaltTests` | Linked (`SALT_ENABLE_BDK` enabled in Debug & Release) |
| Cashu eCash (`Cdk`) | `https://github.com/cashubtc/cdk-swift` | `0.18.8` | `Salt`, `SaltTests` | Linked (`SALT_ENABLE_CDK` enabled in Debug & Release) |
| Shared Mesh (`OrchardMesh`) | `../OrchardMesh` (local sibling package) | local | `Salt`, `SaltTests`, `SaltWidgets` | Linked (wire-compatible with Orchard-App) |
| Ethereum (`web3swift`, `Web3Core`) | `https://github.com/web3swift-team/web3swift` | `3.3.4` | `Salt` | Optional |

---

## 2. Xcode Capabilities & Entitlements

`main/Salt/Salt.entitlements` configures:

- **Near Field Communication Tag Reading (`NDEF`, `TAG`)**: Enables reading/writing NTAG215 `504B` eCash Money Orders (`NDEF`) and setting reversible 4-byte `PWD`/`PACK`/`AUTH0` write protection (`TAG`).
- **Associated Domains**: `applinks:pay.saltwallet.app` — routes physical card taps directly to Salt's `ReceiveECashMoneyOrderSheet` via iOS Background Tag Reading and `NSUserActivity`.
- **Push Notifications (`aps-environment`)**: Required for APNs delivery of background webhook settlement updates and zero-knowledge blind DM wake alerts (`SaltAppDelegate` + `SaltMeshCoordinator`).
- **iOS 26+ Extended Mesh Live Activity (`SaltWidgets`)**: Embedded WidgetKit extension (`com.astndsgn.salt.widgets`) paired with `NSSupportsLiveActivities = YES` and `bluetooth-peripheral` in `Info.plist` for opt-in Extended Mesh Mode.

Update the Apple Team App ID (`RK2U8A9MJV`) in Xcode **Signing & Capabilities** to include **NFC Tag Reading**, **Associated Domains**, **Push Notifications**, and **App Attest** (`DCAppAttestService`). Replace `TEAM_ID.com.astndsgn.salt` in `backend/src/index.ts` (AASA route `/.well-known/apple-app-site-association`) with your Team ID before deploying.

---

## 3. Cloudflare Worker Backend Deployment (`/backend`)

Never store vendor API keys in Swift. All secrets live exclusively as Cloudflare Worker Secrets (`npx wrangler secret put ...`).

### Initial Setup & Local Verification

```bash
cd /Users/imdanielaustin/Github/Salt-App/backend
npm install
npm test
```

### Provision D1, KV, Secrets & Deploy

```bash
cd /Users/imdanielaustin/Github/Salt-App/backend

# 1. Create D1 & KV namespaces and copy their generated IDs into wrangler.jsonc
npx wrangler d1 create salt-wallet-db
npx wrangler kv namespace create MARKETS_KV

# 2. Apply SQLite D1 schema (devices, idempotency_records, tx_tracking, apns_subscriptions, encrypted_checks, wake_handles)
npx wrangler d1 migrations apply salt-wallet-db --remote

# Blind DM Wake Routes (OrchardMesh 2.0 shared contract for Salt & Orchard):
#   POST /v1/register  { wake_id, apns_token, auth_secret, app_namespace?, environment? }
#   POST /v1/revoke    { wake_id, auth_secret }
#   POST /v1/wake      { wake_id, request_id? } -> uniform 202 { ok: true }

# 3. Upload private API keys (never commit these!)
npx wrangler secret put CIRCLE_API_KEY
npx wrangler secret put CIRCLE_GATEWAY_API_KEY
npx wrangler secret put CIRCLE_PAYMASTER_API_KEY
npx wrangler secret put FINNHUB_API_KEY
npx wrangler secret put COINGECKO_API_KEY
npx wrangler secret put OPENSEA_API_KEY
npx wrangler secret put WEBHOOK_HMAC_SECRET
npx wrangler secret put APNS_P8_KEY
npx wrangler secret put APNS_KEY_ID
npx wrangler secret put APNS_TEAM_ID

# 4. Deploy Worker + Durable Object WebSocket hub
npx wrangler deploy
```

Set your deployed Worker URL (`https://salt-api.<your-subdomain>.workers.dev`) under **Settings -> Network & Zero-Secret Relay -> Backend Relay URL** inside the app.

---

## 4. Xcode Build & Unit Test Verification

Run unit tests and simulator verification from `/Users/imdanielaustin/Github/Salt-App`:

```bash
xcodebuild test \
  -project /Users/imdanielaustin/Github/Salt-App/Salt.xcodeproj \
  -scheme Salt \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro'
```

To verify physical device compilation (`CoreNFC` & `AVCaptureSession`):

```bash
xcodebuild build \
  -project /Users/imdanielaustin/Github/Salt-App/Salt.xcodeproj \
  -scheme Salt \
  -destination 'generic/platform=iOS'
```
