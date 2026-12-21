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
