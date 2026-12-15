import type { Env } from "../env";

function base64UrlEncode(data: Uint8Array): string {
  let binary = "";
  for (let i = 0; i < data.byteLength; i++) {
    binary += String.fromCharCode(data[i]);
  }
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function pemToPkcs8Bytes(pem: string): ArrayBuffer {
  const clean = pem
    .replace(/-----BEGIN PRIVATE KEY-----/g, "")
    .replace(/-----END PRIVATE KEY-----/g, "")
    .replace(/\s+/g, "");
  const binary = atob(clean);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes.buffer;
}

async function generateApnsJwt(env: Env): Promise<string | null> {
  if (!env.APNS_KEY_ID || !env.APNS_TEAM_ID || !env.APNS_PRIVATE_KEY_P8) {
    return null;
  }

  const header = base64UrlEncode(
    new TextEncoder().encode(
      JSON.stringify({ alg: "ES256", kid: env.APNS_KEY_ID })
    )
  );
  const claims = base64UrlEncode(
    new TextEncoder().encode(
      JSON.stringify({
        iss: env.APNS_TEAM_ID,
        iat: Math.floor(Date.now() / 1000)
      })
    )
  );

  const signingInput = `${header}.${claims}`;
  const cryptoKey = await crypto.subtle.importKey(
    "pkcs8",
    pemToPkcs8Bytes(env.APNS_PRIVATE_KEY_P8),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"]
  );

  const signature = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    cryptoKey,
    new TextEncoder().encode(signingInput)
  );

  return `${signingInput}.${base64UrlEncode(new Uint8Array(signature))}`;
}

export async function dispatchApnsConfirmation(
  env: Env,
  params: {
    deviceId: string;
    txId: string;
    title: string;
    body: string;
    status: string;
    chainTxHash?: string | null;
  }
): Promise<{ sent: number; pruned: number }> {
  const jwt = await generateApnsJwt(env);
  if (!jwt) {
    return { sent: 0, pruned: 0 };
  }

  const { results } = await env.SALT_DB.prepare(
    `SELECT apns_token, bundle_id, environment
     FROM apns_subscriptions
     WHERE device_id = ?`
  )
    .bind(params.deviceId)
    .all<{ apns_token: string; bundle_id: string; environment: string }>();

  if (!results || results.length === 0) {
    return { sent: 0, pruned: 0 };
  }

  let sent = 0;
  let pruned = 0;

  for (const row of results) {
    const host =
      row.environment === "production"
        ? "api.push.apple.com"
        : "api.sandbox.push.apple.com";

    const payload = {
      aps: {
        alert: {
          title: params.title,
          body: params.body
        },
        sound: "default",
        "content-available": 1
      },
      saltEvent: {
        txId: params.txId,
        status: params.status,
        chainTxHash: params.chainTxHash ?? null
      }
    };

    const res = await fetch(`https://${host}/3/device/${row.apns_token}`, {
      method: "POST",
      headers: {
        authorization: `bearer ${jwt}`,
        "apns-topic": row.bundle_id || env.IOS_BUNDLE_ID,
        "apns-push-type": "alert",
        "apns-priority": "10",
        "content-type": "application/json"
      },
      body: JSON.stringify(payload)
    });

    if (res.ok) {
      sent += 1;
    } else if (res.status === 410 || res.status === 404) {
      await env.SALT_DB.prepare(
        "DELETE FROM apns_subscriptions WHERE apns_token = ?"
      )
        .bind(row.apns_token)
        .run();
      pruned += 1;
    }
  }

  return { sent, pruned };
}
