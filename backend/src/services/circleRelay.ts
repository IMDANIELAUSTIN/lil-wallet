import type { Env } from "../env";

export type StablecoinAction =
  | "send"
  | "bridge"
  | "swap"
  | "earn"
  | "borrow";

export interface StablecoinOperationInput {
  deviceId: string;
  idempotencyKey: string;
  action: StablecoinAction;
  network: "mainnet" | "testnet";
  sourceAddress: string;
  destinationAddress?: string;
  amount: string;
  asset: "USDC" | "EURC";
  sourceChain: string;
  destinationChain?: string;
  eip712Signature?: string;
  gasSponsored: boolean;
}

export interface StablecoinBalanceBreakdown {
  chain: string;
  amount: string;
  isTestnet: boolean;
}

export interface UnifiedStablecoinBalanceResponse {
  asset: "USDC" | "EURC";
  network: "mainnet" | "testnet";
  unifiedTotal: string;
  gasSponsorshipAvailable: boolean;
  breakdowns: StablecoinBalanceBreakdown[];
  provider: string;
}

/**
 * Fetches chain-abstracted Unified Balance via Circle Gateway / App Kit on the server.
 * When live Circle credentials are not yet set in Wrangler secrets, returns an explicit
 * sandbox/unconfigured status rather than embedding secrets on the iOS client.
 */
export async function fetchUnifiedStablecoinBalance(
  env: Env,
  address: string,
  network: "mainnet" | "testnet"
): Promise<UnifiedStablecoinBalanceResponse> {
  if (!env.CIRCLE_API_KEY) {
    return {
      asset: "USDC",
      network,
      unifiedTotal: "0.00",
      gasSponsorshipAvailable: Boolean(env.PAYMASTER_API_KEY),
      breakdowns:
        network === "testnet"
          ? [
              { chain: "Arc Testnet", amount: "0.00", isTestnet: true },
              { chain: "Ethereum Sepolia", amount: "0.00", isTestnet: true },
              { chain: "Base Sepolia", amount: "0.00", isTestnet: true }
            ]
          : [
              { chain: "Arc Mainnet", amount: "0.00", isTestnet: false },
              { chain: "Ethereum", amount: "0.00", isTestnet: false },
              { chain: "Base", amount: "0.00", isTestnet: false },
              { chain: "Arbitrum", amount: "0.00", isTestnet: false }
            ],
      provider: "circle-gateway-relay-standby"
    };
  }

  // Server-only authenticated Gateway / App Kit balance fetch.
  const endpoint =
    network === "testnet"
      ? "https://api-sandbox.circle.com/v1/w3s/developer/gateway/balances"
      : "https://api.circle.com/v1/w3s/developer/gateway/balances";

  const response = await fetch(`${endpoint}?address=${encodeURIComponent(address)}`, {
    headers: {
      authorization: `Bearer ${env.CIRCLE_API_KEY}`,
      accept: "application/json"
    }
  });

  if (!response.ok) {
    throw new Error(`Circle Gateway error (${response.status})`);
  }

  const data = (await response.json()) as {
    data?: {
      unifiedBalance?: string;
      balances?: Array<{ blockchain?: string; amount?: string }>;
    };
  };

  return {
    asset: "USDC",
    network,
    unifiedTotal: data.data?.unifiedBalance ?? "0.00",
    gasSponsorshipAvailable: true,
    breakdowns: (data.data?.balances ?? []).map((item) => ({
      chain: item.blockchain ?? "Unknown",
      amount: item.amount ?? "0.00",
      isTestnet: network === "testnet"
    })),
    provider: "circle-app-kit"
  };
}

/**
 * Initiates a gas-sponsored Circle App Kit / Bridge Kit / Gateway intent cleanly from the Worker,
 * strictly keyed by the client-supplied idempotencyKey UUID.
 */
export async function executeCircleStablecoinOperation(
  env: Env,
  input: StablecoinOperationInput
): Promise<{
  httpStatus: number;
  body: Record<string, unknown>;
}> {
  const txId = crypto.randomUUID();
  const now = Math.floor(Date.now() / 1000);

  if (!env.CIRCLE_API_KEY) {
    if (input.network === "mainnet") {
      return {
        httpStatus: 503,
        body: {
          error: "SERVER_CIRCLE_CREDENTIALS_REQUIRED",
          message:
            "Configure CIRCLE_API_KEY via `wrangler secret put CIRCLE_API_KEY` on the Worker before executing mainnet Circle operations."
        }
      };
    }

    // Testnet learning simulation when secrets aren't bound yet, recorded in D1 so webhook / DO flows remain testable.
    await env.SALT_DB.prepare(
      `INSERT INTO tx_tracking
       (tx_id, device_id, idempotency_key, rail, operation, network, amount_display, asset_symbol, watch_address, status, gas_sponsored, updated_at, created_at)
       VALUES (?, ?, ?, 'circle_arc', ?, ?, ?, ?, ?, 'sponsored', ?, ?, ?)`
    )
      .bind(
        txId,
        input.deviceId,
        input.idempotencyKey,
        input.action,
        input.network,
        input.amount,
        input.asset,
        input.sourceAddress,
        input.gasSponsored ? 1 : 0,
        now,
        now
      )
      .run();

    return {
      httpStatus: 202,
      body: {
        txId,
        idempotencyKey: input.idempotencyKey,
        status: "sponsored",
        rail: "circle_arc",
        action: input.action,
        network: "testnet",
        gasSponsored: input.gasSponsored,
        simulationMode: true,
        message: "Testnet intent queued cleanly via Salt relay (sandbox mode)."
      }
    };
  }

  // Forward to Circle's authenticated App Kit / Gateway / Bridge Kit API using server-held key + idempotencyKey.
  const baseUrl =
    input.network === "testnet"
      ? "https://api-sandbox.circle.com"
      : "https://api.circle.com";

  const upstream = await fetch(`${baseUrl}/v1/w3s/developer/transactions/transfer`, {
    method: "POST",
    headers: {
      authorization: `Bearer ${env.CIRCLE_API_KEY}`,
      "content-type": "application/json"
    },
    body: JSON.stringify({
      idempotencyKey: input.idempotencyKey,
      action: input.action,
      asset: input.asset,
      amount: input.amount,
      sourceChain: input.sourceChain,
      destinationChain: input.destinationChain ?? input.sourceChain,
      sourceAddress: input.sourceAddress,
      destinationAddress: input.destinationAddress ?? input.sourceAddress,
      signature: input.eip712Signature,
      feeLevel: input.gasSponsored ? "SPONSORED" : "MEDIUM"
    })
  });

  const rawJson = (await upstream.json().catch(() => ({}))) as Record<
    string,
    unknown
  >;

  if (!upstream.ok) {
    return {
      httpStatus: upstream.status,
      body: {
        error: "CIRCLE_UPSTREAM_REJECTED",
        txId,
        idempotencyKey: input.idempotencyKey,
        upstream: rawJson
      }
    };
  }

  await env.SALT_DB.prepare(
    `INSERT INTO tx_tracking
     (tx_id, device_id, idempotency_key, rail, operation, network, amount_display, asset_symbol, watch_address, status, gas_sponsored, updated_at, created_at)
     VALUES (?, ?, ?, 'circle_arc', ?, ?, ?, ?, ?, 'initiated', ?, ?, ?)`
  )
    .bind(
      txId,
      input.deviceId,
      input.idempotencyKey,
      input.action,
      input.network,
      input.amount,
      input.asset,
      input.sourceAddress,
      input.gasSponsored ? 1 : 0,
      now,
      now
    )
    .run();

  return {
    httpStatus: 202,
    body: {
      txId,
      idempotencyKey: input.idempotencyKey,
      status: "initiated",
      rail: "circle_arc",
      gasSponsored: input.gasSponsored,
      upstream: rawJson
    }
  };
}
