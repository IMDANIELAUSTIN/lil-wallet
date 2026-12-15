import { describe, it, expect } from "vitest";
import app from "../src/index";
import { verifyWebhookHmacSha256 } from "../src/security/attestation";
import { isValidUUID, sha256Hex } from "../src/security/idempotency";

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
});
