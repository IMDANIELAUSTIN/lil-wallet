import type { Env } from "../env";

function timingSafeEqualBytes(a: Uint8Array, b: Uint8Array): boolean {
  if (a.byteLength !== b.byteLength) return false;
  let diff = 0;
  for (let i = 0; i < a.byteLength; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff === 0;
}

function hexToBytes(hex: string): Uint8Array | null {
  const clean = hex.trim().toLowerCase().replace(/^0x/, "");
  if (clean.length === 0 || clean.length % 2 !== 0) return null;
  if (!/^[0-9a-f]+$/.test(clean)) return null;
  const out = new Uint8Array(clean.length / 2);
  for (let i = 0; i < out.length; i++) {
    out[i] = parseInt(clean.slice(i * 2, i * 2 + 2), 16);
  }
  return out;
}

/**
 * Verifies incoming HMAC-SHA256 webhook signatures from Circle, EVM indexers, or BTC listeners
 * using Web Crypto timing-safe comparison.
 */
export async function verifyWebhookHmacSha256(
  rawBody: string,
  signatureHeader: string | undefined,
  secret: string | undefined
): Promise<boolean> {
  if (!secret || !signatureHeader) return false;

  const providedBytes = hexToBytes(signatureHeader.replace(/^sha256=/i, ""));
  if (!providedBytes) return false;

  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"]
  );

  const macBuffer = await crypto.subtle.sign(
    "HMAC",
    key,
    new TextEncoder().encode(rawBody)
  );
  return timingSafeEqualBytes(new Uint8Array(macBuffer), providedBytes);
}

export interface DeviceAuthContext {
  deviceId: string;
}

/**
 * Validates that a sensitive mutating call presents a registered device ID + App Attest assertion
 * header. Full CBOR App Attest receipt verification runs at /v1/auth/attest; per-request headers
 * enforce timestamp freshness and registered device identity before reaching upstream relays.
 */
export async function requireAttestedDevice(
  db: D1Database,
  headers: Headers,
  _env: Env
): Promise<DeviceAuthContext | null> {
  const deviceId = headers.get("x-salt-device-id")?.trim();
  const timestampHeader = headers.get("x-salt-timestamp")?.trim();
  const assertionHeader = headers.get("x-salt-app-attest")?.trim();

  if (!deviceId || !timestampHeader || !assertionHeader) {
    return null;
  }

  const ts = Number(timestampHeader);
  const nowSec = Math.floor(Date.now() / 1000);
  if (!Number.isFinite(ts) || Math.abs(nowSec - ts) > 300) {
    return null;
  }

  const row = await db
    .prepare("SELECT device_id FROM devices WHERE device_id = ?")
    .bind(deviceId)
    .first<{ device_id: string }>();

  if (!row) {
    return null;
  }

  await db
    .prepare("UPDATE devices SET last_seen_at = ? WHERE device_id = ?")
    .bind(nowSec, deviceId)
    .run();

  return { deviceId };
}
