import { DurableObject } from "cloudflare:workers";
import type { Env } from "../env";

export interface StatusBroadcastEvent {
  type: "tx_status";
  txId: string;
  idempotencyKey: string;
  rail: string;
  status: string;
  chainTxHash?: string | null;
  updatedAt: number;
}

/**
 * Per-device Hibernatable WebSocket Durable Object.
 * Pushes sub-second confirmation events to open SwiftUI views while hibernating at near-zero cost.
 */
export class UserStatusDurableObject extends DurableObject<Env> {
  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    ctx.blockConcurrencyWhile(async () => {
      this.ctx.storage.sql.exec(`
        CREATE TABLE IF NOT EXISTS recent_events (
          tx_id TEXT PRIMARY KEY,
          payload_json TEXT NOT NULL,
          updated_at INTEGER NOT NULL
        )
      `);
    });
  }

  override async fetch(request: Request): Promise<Response> {
    if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket") {
      return new Response("Expected WebSocket upgrade", { status: 426 });
    }

    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);

    // Hibernatable WebSocket keeps idle cost near $0 when no frames flow.
    this.ctx.acceptWebSocket(server);

    // Replay latest recent statuses immediately upon reconnect so no webhook update is lost.
    const recent = this.ctx.storage.sql
      .exec<{ payload_json: string }>(
        "SELECT payload_json FROM recent_events ORDER BY updated_at DESC LIMIT 10"
      )
      .toArray();

    for (const row of recent.reverse()) {
      server.send(row.payload_json);
    }

    return new Response(null, { status: 101, webSocket: client });
  }

  async broadcastEvent(event: StatusBroadcastEvent): Promise<void> {
    const json = JSON.stringify(event);

    this.ctx.storage.sql.exec(
      `INSERT INTO recent_events (tx_id, payload_json, updated_at)
       VALUES (?, ?, ?)
       ON CONFLICT(tx_id) DO UPDATE SET
         payload_json = excluded.payload_json,
         updated_at = excluded.updated_at`,
      event.txId,
      json,
      event.updatedAt
    );

    const sockets = this.ctx.getWebSockets();
    for (const ws of sockets) {
      try {
        ws.send(json);
      } catch {
        try {
          ws.close(1011, "Socket send failed");
        } catch {
          // Ignore close errors on dead handles.
        }
      }
    }
  }

  override async webSocketMessage(
    ws: WebSocket,
    message: string | ArrayBuffer
  ): Promise<void> {
    if (message === "ping") {
      ws.send(JSON.stringify({ type: "pong", ts: Math.floor(Date.now() / 1000) }));
    }
  }

  override async webSocketClose(
    ws: WebSocket,
    code: number,
    reason: string
  ): Promise<void> {
    try {
      ws.close(code, reason);
    } catch {
      // Already closed.
    }
  }
}
