import { describe, it, expect, vi } from "vitest";

vi.mock("cloudflare:workers", () => ({
  DurableObject: class {}
}));

import app from "../src/index";
import { verifyWebhookHmacSha256 } from "../src/security/attestation";
import { isValidUUID, sha256Hex } from "../src/security/idempotency";
import { sanitizePlaidItemForClient } from "../src/services/plaid";

describe("Salt Backend Security & Universal Link Contracts", () => {
  it("validates RFC-4122 UUID idempotency keys strictly", () => {
    expect(isValidUUID("550e8400-e29b-41d4-a716-446655440000")).toBe(true);
    expect(isValidUUID("not-a-uuid")).toBe(false);
    expect(isValidUUID(undefined)).toBe(false);
  });

  it("computes deterministic SHA-256 request digests", async () => {
    const a = await sha256Hex('{"amount":"10.00"}');
    const b = await sha256Hex('{"amount":"10.00"}');
    const c = await sha256Hex('{"amount":"10.01"}');
    expect(a).toBe(b);
    expect(a).not.toBe(c);
  });

  it("verifies HMAC-SHA256 webhook signatures with timing-safe comparison", async () => {
    const secret = "test_webhook_secret_key";
    const body = JSON.stringify({ eventType: "transfer.completed", status: "confirmed" });

    const key = await crypto.subtle.importKey(
      "raw",
      new TextEncoder().encode(secret),
      { name: "HMAC", hash: "SHA-256" },
      false,
      ["sign"]
    );
    const mac = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(body));
    const sigHex = Array.from(new Uint8Array(mac))
      .map((x) => x.toString(16).padStart(2, "0"))
      .join("");

    expect(await verifyWebhookHmacSha256(body, `sha256=${sigHex}`, secret)).toBe(true);
    expect(await verifyWebhookHmacSha256(body, `sha256=${"0".repeat(64)}`, secret)).toBe(false);
  });

  it("serves apple-app-site-association for Universal Link NDEF Money Orders", async () => {
    const res = await app.request(
      "/.well-known/apple-app-site-association",
      undefined,
      {
        APPLE_TEAM_ID: "RK2U8A9MJV",
        IOS_BUNDLE_ID: "com.astndsgn.salt",
        APNS_ENVIRONMENT: "sandbox"
      } as never
    );

    expect(res.status).toBe(200);
    const json = (await res.json()) as {
      applinks: { details: Array<{ appIDs: string[]; components: Array<Record<string, string>> }> };
    };
    expect(json.applinks.details[0].appIDs).toContain("RK2U8A9MJV.com.astndsgn.salt");
    expect(json.applinks.details[0].components.some((c) => c["/"] === "/ecash/receive")).toBe(true);
  });

  it("never exposes Plaid access_token in sanitized client responses", () => {
    const sanitized = sanitizePlaidItemForClient({
      item_id: "item_123",
      institution_id: "ins_1",
      institution_name: "First Platypus Bank",
      environment: "sandbox",
      access_token: "access-sandbox-secret-token"
    });
    expect(sanitized.itemId).toBe("item_123");
    expect("access_token" in sanitized).toBe(false);
    expect(JSON.stringify(sanitized)).not.toContain("access-sandbox-secret-token");
  });

  it("redirects Hosted Plaid Link callback cleanly to salt://plaid-callback", async () => {
    const res = await app.request("/v1/plaid/hosted-link?public_token=public-sandbox-abc&institution_name=Platypus");
    expect(res.status).toBe(200);
    const html = await res.text();
    expect(html).toContain("salt://plaid-callback?public_token=public-sandbox-abc&institution_name=Platypus");
  });

  it("rejects unauthenticated Plaid portfolio and Medal mint requests", async () => {
    const plaidRes = await app.request("/v1/plaid/portfolio", undefined, {} as never);
    expect(plaidRes.status).toBe(401);

    const medalRes = await app.request(
      "/v1/medals/mint",
      { method: "POST", body: "{}" },
      {} as never
    );
    expect(medalRes.status).toBe(401);
  });

  it("serves visible FFmpeg / LGPL source notices on /support and /legal/ffmpeg", async () => {
    const supportRes = await app.request("/support");
    expect(supportRes.status).toBe(200);
    const supportHtml = await supportRes.text();
    expect(supportHtml).toContain("FFmpeg 9.0.2");
    expect(supportHtml).toContain("https://ffmpeg.org/legal.html");
    expect(supportHtml).toContain("https://ffmpeg.org/releases/ffmpeg-9.0.2.tar.xz");
    expect(supportHtml).toContain("not a substitute for jurisdiction-specific legal review");

    const legalRes = await app.request("/legal/ffmpeg");
    expect(legalRes.status).toBe(200);
    const legalHtml = await legalRes.text();
    expect(legalHtml).toContain("CONFIG_GPL=0");
    expect(legalHtml).toContain("Scripts/build-ffmpeg-ios.sh");
    expect(legalHtml).toContain("https://github.com/arthenica/ffmpeg-kit-next/tree/v9.0.2");
    expect(legalHtml).toContain("https://www.gnu.org/licenses/lgpl-3.0.html");
  });
});

interface MockWakeRow {
  wake_id_hash: string;
  secret_digest_hex: string;
  app_namespace: "salt" | "orchard";
  bundle_id: string;
  apns_token: string;
  environment: "sandbox" | "production";
  created_at: number;
  updated_at: number;
  expires_at: number;
  revoked_at: number | null;
}

function createMockWakeEnv(apnsPem: string) {
  const rows = new Map<string, MockWakeRow>();
  const kv = new Map<string, string>();

  const SALT_DB = {
    prepare(sql: string) {
      return {
        bind(...args: unknown[]) {
          return {
            async first<T>() {
              if (sql.includes("FROM wake_handles")) {
                const hash = String(args[0]);
                const row = rows.get(hash);
                if (!row) return null;
                if (sql.includes("expires_at > ?")) {
                  const now = Number(args[1]);
                  if (row.revoked_at !== null || row.expires_at <= now) return null;
                }
                return row as unknown as T;
              }
              return null;
            },
            async run() {
              if (sql.includes("INSERT INTO wake_handles")) {
                const [
                  wake_id_hash,
                  secret_digest_hex,
                  app_namespace,
                  bundle_id,
                  apns_token,
                  environment,
                  created_at,
                  updated_at,
                  expires_at
                ] = args as [
                  string,
                  string,
                  "salt" | "orchard",
                  string,
                  string,
                  "sandbox" | "production",
                  number,
                  number,
                  number
                ];
                rows.set(wake_id_hash, {
                  wake_id_hash,
                  secret_digest_hex,
                  app_namespace,
                  bundle_id,
                  apns_token,
                  environment,
                  created_at,
                  updated_at,
                  expires_at,
                  revoked_at: null
                });
              } else if (sql.includes("DELETE FROM wake_handles")) {
                rows.delete(String(args[0]));
              }
              return { success: true };
            }
          };
        }
      };
    }
  };

  const MARKETS_KV = {
    async get(key: string) {
      return kv.get(key) ?? null;
    },
    async put(key: string, value: string) {
      kv.set(key, value);
    },
    async delete(key: string) {
      kv.delete(key);
    }
  };

  return {
    rows,
    kv,
    env: {
      SALT_DB,
      MARKETS_KV,
      IOS_BUNDLE_ID: "com.astndsgn.salt",
      ORCHARD_IOS_BUNDLE_ID: "com.astndsgn.orchard",
      APPLE_TEAM_ID: "RK2U8A9MJV",
      APNS_ENVIRONMENT: "sandbox",
      APNS_KEY_ID: "TESTKEY123",
      APNS_TEAM_ID: "RK2U8A9MJV",
      APNS_PRIVATE_KEY_P8: apnsPem
    }
  };
}

async function generateEphemeralApnsPem(): Promise<string> {
  const keyPair = (await crypto.subtle.generateKey(
    { name: "ECDSA", namedCurve: "P-256" },
    true,
    ["sign", "verify"]
  )) as CryptoKeyPair;
  const exported = (await crypto.subtle.exportKey("pkcs8", keyPair.privateKey)) as ArrayBuffer;
  const pkcs8 = new Uint8Array(exported);
  let binary = "";
  for (let i = 0; i < pkcs8.byteLength; i++) {
    binary += String.fromCharCode(pkcs8[i]);
  }
  return `-----BEGIN PRIVATE KEY-----\n${btoa(binary)}\n-----END PRIVATE KEY-----`;
}

describe("Zero-Knowledge Blind DM Wake APNs Routes (/v1/register, /v1/wake, /v1/revoke)", () => {
  it("registers Salt & Orchard handles, enforces auth_secret, dispatches generic APNs wakes, throttles, prunes 410s, and revokes", async () => {
    const pem = await generateEphemeralApnsPem();
    const { env, rows } = createMockWakeEnv(pem);

    const apnsCalls: Array<{ url: string; headers: Record<string, string>; body: Record<string, unknown> }> = [];
    let nextApnsStatus = 200;
    const fetchSpy = vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
      const url = typeof input === "string" ? input : input instanceof URL ? input.toString() : input.url;
      const headers = (init?.headers ?? {}) as Record<string, string>;
      const body = JSON.parse(String(init?.body ?? "{}")) as Record<string, unknown>;
      apnsCalls.push({ url, headers, body });
      return new Response(null, { status: nextApnsStatus });
    });

    try {
      const saltWakeId = "a".repeat(64);
      const saltSecret = "1".repeat(64);
      const saltToken = "c".repeat(64);

      // 1. Register Salt handle
      const regSalt = await app.request(
        "/v1/register",
        {
          method: "POST",
          headers: { "content-type": "application/json" },
          body: JSON.stringify({
            wake_id: saltWakeId,
            apns_token: saltToken,
            auth_secret: saltSecret,
            app_namespace: "salt",
            environment: "sandbox"
          })
        },
        env as never
      );
      expect(regSalt.status).toBe(200);
      // Confirm raw wake_id is NOT stored as key (SHA-256 hash stored instead)
      expect(rows.has(saltWakeId)).toBe(false);
      expect(rows.has(await sha256Hex(saltWakeId))).toBe(true);

      // 2. Reject wrong auth_secret on existing handle with 403
      const badUpdate = await app.request(
        "/v1/register",
        {
          method: "POST",
          headers: { "content-type": "application/json" },
          body: JSON.stringify({
            wake_id: saltWakeId,
            apns_token: "d".repeat(64),
            auth_secret: "9".repeat(64),
            app_namespace: "salt"
          })
        },
        env as never
      );
      expect(badUpdate.status).toBe(403);

      // 3. Register Orchard handle
      const orchardWakeId = "b".repeat(64);
      const orchardSecret = "2".repeat(64);
      const orchardToken = "e".repeat(64);
      const regOrchard = await app.request(
        "/v1/register",
        {
          method: "POST",
          headers: { "content-type": "application/json" },
          body: JSON.stringify({
            wake_id: orchardWakeId,
            apns_token: orchardToken,
            auth_secret: orchardSecret,
            app_namespace: "orchard",
            environment: "production"
          })
        },
        env as never
      );
      expect(regOrchard.status).toBe(200);

      // 4. Wake Salt handle -> dispatches sandbox APNs with Salt bundle & generic body
      const wakeSalt1 = await app.request(
        "/v1/wake",
        {
          method: "POST",
          headers: { "content-type": "application/json", "cf-connecting-ip": "203.0.113.10" },
          body: JSON.stringify({ wake_id: saltWakeId, request_id: "req-salt-1" })
        },
        env as never
      );
      expect(wakeSalt1.status).toBe(202);
      expect(apnsCalls.length).toBe(1);
      expect(apnsCalls[0].url).toBe(`https://api.sandbox.push.apple.com/3/device/${saltToken}`);
      expect(apnsCalls[0].headers["apns-topic"]).toBe("com.astndsgn.salt");
      expect(apnsCalls[0].headers["apns-collapse-id"]).toBe("salt-dm-wake");
      expect(apnsCalls[0].body.orchard_wake_kind).toBe("dm");
      expect(apnsCalls[0].body.wake_id).toBe("req-salt-1");
      expect((apnsCalls[0].body.aps as { alert: { body: string } }).alert.body).toBe(
        "You have a new encrypted message."
      );

      // 5. Immediate second wake hits 15s cooldown -> returns uniform 202 without calling APNs
      const wakeSaltThrottled = await app.request(
        "/v1/wake",
        {
          method: "POST",
          headers: { "content-type": "application/json", "cf-connecting-ip": "203.0.113.10" },
          body: JSON.stringify({ wake_id: saltWakeId, request_id: "req-salt-2" })
        },
        env as never
      );
      expect(wakeSaltThrottled.status).toBe(202);
      expect(apnsCalls.length).toBe(1);

      // 6. Unknown wake_id returns uniform non-enumerating 202 and makes zero APNs calls
      const wakeUnknown = await app.request(
        "/v1/wake",
        {
          method: "POST",
          headers: { "content-type": "application/json", "cf-connecting-ip": "203.0.113.10" },
          body: JSON.stringify({ wake_id: "f".repeat(64) })
        },
        env as never
      );
      expect(wakeUnknown.status).toBe(202);
      expect(apnsCalls.length).toBe(1);

      // 7. Wake Orchard handle with APNs 410 -> targets production APNs + Orchard bundle & prunes dead handle
      nextApnsStatus = 410;
      const wakeOrchard = await app.request(
        "/v1/wake",
        {
          method: "POST",
          headers: { "content-type": "application/json", "cf-connecting-ip": "203.0.113.10" },
          body: JSON.stringify({ wake_id: orchardWakeId, request_id: "req-orchard-1" })
        },
        env as never
      );
      expect(wakeOrchard.status).toBe(202);
      expect(apnsCalls.length).toBe(2);
      expect(apnsCalls[1].url).toBe(`https://api.push.apple.com/3/device/${orchardToken}`);
      expect(apnsCalls[1].headers["apns-topic"]).toBe("com.astndsgn.orchard");
      expect(apnsCalls[1].headers["apns-collapse-id"]).toBe("orchard-dm-wake");
      expect(rows.has(await sha256Hex(orchardWakeId))).toBe(false);

      // 8. Revoke Salt handle: wrong secret -> 403, right secret -> 200 & deletes row
      const badRevoke = await app.request(
        "/v1/revoke",
        {
          method: "POST",
          headers: { "content-type": "application/json" },
          body: JSON.stringify({ wake_id: saltWakeId, auth_secret: "9".repeat(64) })
        },
        env as never
      );
      expect(badRevoke.status).toBe(403);

      const okRevoke = await app.request(
        "/v1/revoke",
        {
          method: "POST",
          headers: { "content-type": "application/json" },
          body: JSON.stringify({ wake_id: saltWakeId, auth_secret: saltSecret })
        },
        env as never
      );
      expect(okRevoke.status).toBe(200);
      expect(rows.has(await sha256Hex(saltWakeId))).toBe(false);
    } finally {
      fetchSpy.mockRestore();
    }
  });
});
