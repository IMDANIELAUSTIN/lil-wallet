import type { Env } from "../env";

export interface SanitizedPlaidItem {
  itemId: string;
  institutionId: string | null;
  institutionName: string;
  environment: string;
  status: string;
}

export interface PlaidAccountDTO {
  accountId: string;
  institutionName: string;
  name: string;
  mask: string | null;
  type: "checking" | "savings" | "brokerage" | "retirement";
  balanceUSD: number;
}

export interface PlaidHoldingDTO {
  holdingId: string;
  institutionName: string;
  symbol: string;
  name: string;
  securityType: "etf" | "stock" | "bond" | "mutualFund" | "cash";
  quantity: number;
  valueUSD: number;
  costBasisUSD: number | null;
}

export interface PlaidPortfolioResponse {
  source: "plaid-live" | "plaid-standby";
  totalCashUSD: number;
  totalInvestmentsUSD: number;
  institutions: SanitizedPlaidItem[];
  accounts: PlaidAccountDTO[];
  holdings: PlaidHoldingDTO[];
}

function plaidBaseURL(env: Env): string {
  switch ((env.PLAID_ENV ?? "sandbox").toLowerCase()) {
    case "production":
      return "https://production.plaid.com";
    case "development":
      return "https://development.plaid.com";
    default:
      return "https://sandbox.plaid.com";
  }
}

export function sanitizePlaidItemForClient(row: {
  item_id: string;
  institution_id?: string | null;
  institution_name: string;
  environment: string;
  access_token?: string;
}): SanitizedPlaidItem {
  return {
    itemId: row.item_id,
    institutionId: row.institution_id ?? null,
    institutionName: row.institution_name,
    environment: row.environment,
    status: "linked"
  };
}

export async function createPlaidLinkToken(
  env: Env,
  deviceId: string
): Promise<{
  linkToken: string | null;
  hostedLinkUrl: string | null;
  mode: "live" | "standby";
  message: string;
}> {
  if (!env.PLAID_CLIENT_ID || !env.PLAID_SECRET) {
    return {
      linkToken: null,
      hostedLinkUrl: null,
      mode: "standby",
      message: "Plaid Worker secrets are not configured yet; use Plaid Sandbox Preview on iOS."
    };
  }

  const redirectUri = env.PLAID_REDIRECT_URI ?? "https://api.saltwallet.app/v1/plaid/hosted-link";
  const res = await fetch(`${plaidBaseURL(env)}/link/token/create`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({
      client_id: env.PLAID_CLIENT_ID,
      secret: env.PLAID_SECRET,
      user: { client_user_id: deviceId },
      client_name: "Salt",
      products: ["investments", "auth"],
      country_codes: ["US"],
      language: "en",
      hosted_link: {
        completion_redirect_uri: redirectUri
      }
    })
  });

  const json = (await res.json().catch(() => null)) as {
    link_token?: string;
    hosted_link_url?: string;
    error_message?: string;
  } | null;

  if (!res.ok || !json?.link_token) {
    return {
      linkToken: null,
      hostedLinkUrl: null,
      mode: "standby",
      message: json?.error_message ?? `Plaid link token error (${res.status})`
    };
  }

  return {
    linkToken: json.link_token,
    hostedLinkUrl: json.hosted_link_url ?? null,
    mode: "live",
    message: "Hosted Plaid Link ready."
  };
}

export async function exchangePlaidPublicToken(
  env: Env,
  deviceId: string,
  publicToken: string,
  institutionName: string,
  institutionId?: string
): Promise<{ httpStatus: number; body: Record<string, unknown> }> {
  if (!env.PLAID_CLIENT_ID || !env.PLAID_SECRET) {
    return {
      httpStatus: 503,
      body: { error: "PLAID_SECRETS_UNCONFIGURED", mode: "standby" }
    };
  }

  const res = await fetch(`${plaidBaseURL(env)}/item/public_token/exchange`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({
      client_id: env.PLAID_CLIENT_ID,
      secret: env.PLAID_SECRET,
      public_token: publicToken
    })
  });

  const json = (await res.json().catch(() => null)) as {
    access_token?: string;
    item_id?: string;
    error_message?: string;
  } | null;

  if (!res.ok || !json?.access_token || !json?.item_id) {
    return {
      httpStatus: 502,
      body: { error: "PLAID_EXCHANGE_FAILED", message: json?.error_message ?? "Exchange failed" }
    };
  }

  const now = Math.floor(Date.now() / 1000);
  const environment = (env.PLAID_ENV ?? "sandbox").toLowerCase();

  await env.SALT_DB.prepare(
    `INSERT INTO plaid_items
     (item_id, device_id, institution_id, institution_name, access_token, environment, created_at, updated_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?)
     ON CONFLICT(item_id) DO UPDATE SET
       access_token = excluded.access_token,
       institution_name = excluded.institution_name,
       updated_at = excluded.updated_at`
  )
    .bind(
      json.item_id,
      deviceId,
      institutionId ?? null,
      institutionName,
      json.access_token,
      environment,
      now,
      now
    )
    .run();

  return {
    httpStatus: 200,
    body: {
      item: sanitizePlaidItemForClient({
        item_id: json.item_id,
        institution_id: institutionId ?? null,
        institution_name: institutionName,
        environment
      })
    }
  };
}

export async function fetchPlaidPortfolioForDevice(
  env: Env,
  deviceId: string
): Promise<PlaidPortfolioResponse> {
  const { results } = await env.SALT_DB.prepare(
    `SELECT item_id, institution_id, institution_name, access_token, environment
     FROM plaid_items WHERE device_id = ? ORDER BY updated_at DESC`
  )
    .bind(deviceId)
    .all<{
      item_id: string;
      institution_id: string | null;
      institution_name: string;
      access_token: string;
      environment: string;
    }>();

  const rows = results ?? [];
  const sanitizedInstitutions = rows.map((r) => sanitizePlaidItemForClient(r));

  if (!env.PLAID_CLIENT_ID || !env.PLAID_SECRET || rows.length === 0) {
    return {
      source: "plaid-standby",
      totalCashUSD: 0,
      totalInvestmentsUSD: 0,
      institutions: sanitizedInstitutions,
      accounts: [],
      holdings: []
    };
  }

  const accounts: PlaidAccountDTO[] = [];
  const holdings: PlaidHoldingDTO[] = [];
  let totalCashUSD = 0;
  let totalInvestmentsUSD = 0;

  for (const row of rows) {
    const balRes = await fetch(`${plaidBaseURL(env)}/accounts/balance/get`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        client_id: env.PLAID_CLIENT_ID,
        secret: env.PLAID_SECRET,
        access_token: row.access_token
      })
    });

    if (balRes.ok) {
      const balJson = (await balRes.json().catch(() => null)) as {
        accounts?: Array<{
          account_id: string;
          name: string;
          mask?: string | null;
          type?: string;
          subtype?: string;
          balances?: { current?: number | null; available?: number | null };
        }>;
      } | null;

      for (const acc of balJson?.accounts ?? []) {
        const balance = Math.max(0, acc.balances?.current ?? acc.balances?.available ?? 0);
        const rawType = (acc.type ?? "").toLowerCase();
        const rawSubtype = (acc.subtype ?? "").toLowerCase();
        const mappedType: PlaidAccountDTO["type"] =
          rawType === "investment"
            ? rawSubtype.includes("ira") || rawSubtype.includes("401")
              ? "retirement"
              : "brokerage"
            : rawSubtype.includes("savings")
              ? "savings"
              : "checking";

        if (mappedType === "checking" || mappedType === "savings") {
          totalCashUSD += balance;
        } else {
          totalInvestmentsUSD += balance;
        }

        accounts.push({
          accountId: acc.account_id,
          institutionName: row.institution_name,
          name: acc.name,
          mask: acc.mask ?? null,
          type: mappedType,
          balanceUSD: balance
        });
      }
    }

    const holdRes = await fetch(`${plaidBaseURL(env)}/investments/holdings/get`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        client_id: env.PLAID_CLIENT_ID,
        secret: env.PLAID_SECRET,
        access_token: row.access_token
      })
    });

    if (holdRes.ok) {
      const holdJson = (await holdRes.json().catch(() => null)) as {
        holdings?: Array<{
          account_id: string;
          security_id: string;
          quantity: number;
          institution_value: number;
          cost_basis?: number | null;
        }>;
        securities?: Array<{
          security_id: string;
          ticker_symbol?: string | null;
          name?: string | null;
          type?: string | null;
        }>;
      } | null;

      const secMap = new Map(
        (holdJson?.securities ?? []).map((s) => [s.security_id, s])
      );

      for (const h of holdJson?.holdings ?? []) {
        const sec = secMap.get(h.security_id);
        const rawSecType = (sec?.type ?? "").toLowerCase();
        const mappedSecType: PlaidHoldingDTO["securityType"] =
          rawSecType === "etf"
            ? "etf"
            : rawSecType === "fixed income" || rawSecType === "bond"
              ? "bond"
              : rawSecType === "mutual fund"
                ? "mutualFund"
                : rawSecType === "cash"
                  ? "cash"
                  : "stock";

        holdings.push({
          holdingId: `${h.account_id}:${h.security_id}`,
          institutionName: row.institution_name,
          symbol: sec?.ticker_symbol ?? "SEC",
          name: sec?.name ?? "Security",
          securityType: mappedSecType,
          quantity: h.quantity,
          valueUSD: Math.max(0, h.institution_value),
          costBasisUSD: h.cost_basis ?? null
        });
      }
    }
  }

  return {
    source: "plaid-live",
    totalCashUSD,
    totalInvestmentsUSD,
    institutions: sanitizedInstitutions,
    accounts,
    holdings
  };
}

export async function removePlaidItem(
  env: Env,
  deviceId: string,
  itemId: string
): Promise<boolean> {
  const row = await env.SALT_DB.prepare(
    `SELECT access_token FROM plaid_items WHERE item_id = ? AND device_id = ?`
  )
    .bind(itemId, deviceId)
    .first<{ access_token: string }>();

  if (!row) return false;

  if (env.PLAID_CLIENT_ID && env.PLAID_SECRET) {
    await fetch(`${plaidBaseURL(env)}/item/remove`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        client_id: env.PLAID_CLIENT_ID,
        secret: env.PLAID_SECRET,
        access_token: row.access_token
      })
    }).catch(() => null);
  }

  await env.SALT_DB.prepare(
    `DELETE FROM plaid_items WHERE item_id = ? AND device_id = ?`
  )
    .bind(itemId, deviceId)
    .run();

  return true;
}
