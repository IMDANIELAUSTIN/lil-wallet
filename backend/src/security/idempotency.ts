export interface IdempotentResult {
  httpStatus: number;
  body: Record<string, unknown>;
}

const UUID_REGEX =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function isValidUUID(value: string | undefined | null): value is string {
  return Boolean(value && UUID_REGEX.test(value));
}

export async function sha256Hex(rawBody: string): Promise<string> {
  const bytes = new TextEncoder().encode(rawBody);
  const hashBuffer = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(hashBuffer))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

/**
 * Atomically enforces per-device UUID idempotency using Cloudflare D1.
 * Prevents double charges or duplicate gas sponsorships when mobile networks drop mid-flight.
 */
export async function withIdempotency(
  db: D1Database,
  params: {
    deviceId: string;
    idempotencyKey: string;
    endpoint: string;
    requestDigest: string;
  },
  execute: () => Promise<IdempotentResult>
): Promise<{ replayed: boolean; httpStatus: number; body: Record<string, unknown> }> {
  const now = Math.floor(Date.now() / 1000);

  // Attempt atomic claim of the (device_id, idempotency_key) slot.
  const insertResult = await db
    .prepare(
      `INSERT OR IGNORE INTO idempotency_records
       (device_id, idempotency_key, endpoint, request_digest, status, created_at, updated_at)
       VALUES (?, ?, ?, ?, 'IN_PROGRESS', ?, ?)`
    )
    .bind(
      params.deviceId,
      params.idempotencyKey,
      params.endpoint,
      params.requestDigest,
      now,
      now
    )
    .run();

  const inserted = (insertResult.meta?.changes ?? 0) > 0;

  if (!inserted) {
    const existing = await db
      .prepare(
        `SELECT endpoint, request_digest, status, http_status, response_json
         FROM idempotency_records
         WHERE device_id = ? AND idempotency_key = ?`
      )
      .bind(params.deviceId, params.idempotencyKey)
      .first<{
        endpoint: string;
        request_digest: string;
        status: "IN_PROGRESS" | "COMPLETED" | "FAILED";
        http_status: number | null;
        response_json: string | null;
      }>();

    if (!existing) {
      return {
        replayed: false,
        httpStatus: 409,
        body: { error: "IDEMPOTENCY_STATE_UNAVAILABLE" }
      };
    }

    if (
      existing.endpoint !== params.endpoint ||
      existing.request_digest !== params.requestDigest
    ) {
      return {
        replayed: true,
        httpStatus: 409,
        body: {
          error: "IDEMPOTENCY_PAYLOAD_MISMATCH",
          message:
            "This idempotencyKey was already used for a different request payload."
        }
      };
    }

    if (existing.status === "IN_PROGRESS") {
      return {
        replayed: true,
        httpStatus: 202,
        body: {
          status: "in_progress",
          idempotencyKey: params.idempotencyKey,
          message: "Original request is still settling."
        }
      };
    }

    const parsedBody = existing.response_json
      ? (JSON.parse(existing.response_json) as Record<string, unknown>)
      : {};

    return {
      replayed: true,
      httpStatus: existing.http_status ?? 200,
      body: {
        ...parsedBody,
        idempotencyReplayed: true
      }
    };
  }

  try {
    const result = await execute();
    const serialized = JSON.stringify(result.body);
    const updatedAt = Math.floor(Date.now() / 1000);
    const finalStatus = result.httpStatus >= 500 ? "FAILED" : "COMPLETED";

    await db
      .prepare(
        `UPDATE idempotency_records
         SET status = ?, http_status = ?, response_json = ?, updated_at = ?
         WHERE device_id = ? AND idempotency_key = ?`
      )
      .bind(
        finalStatus,
        result.httpStatus,
        serialized,
        updatedAt,
        params.deviceId,
        params.idempotencyKey
      )
      .run();

    return {
      replayed: false,
      httpStatus: result.httpStatus,
      body: result.body
    };
  } catch (err) {
    const updatedAt = Math.floor(Date.now() / 1000);
    await db
      .prepare(
        `UPDATE idempotency_records
         SET status = 'FAILED', http_status = 500, response_json = ?, updated_at = ?
         WHERE device_id = ? AND idempotency_key = ?`
      )
      .bind(
        JSON.stringify({
          error: "UPSTREAM_EXECUTION_FAILED",
          detail: err instanceof Error ? err.message : "Unknown error"
        }),
        updatedAt,
        params.deviceId,
        params.idempotencyKey
      )
      .run();

    throw err;
  }
}
