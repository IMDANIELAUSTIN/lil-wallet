import type { Env } from "../env";

export type MarketAssetClass = "stock" | "crypto";
export type MarketRange = "1D" | "1W" | "1M" | "3M" | "1Y";

export interface MarketCandle {
  timestamp: number; // Unix seconds
  open: number;
  high: number;
  low: number;
  close: number;
  isMarketClosed?: boolean;
}

export interface MarketSeries {
  symbol: string;
  name: string;
  exchange: string;
  assetClass: MarketAssetClass;
  currentPrice: number;
  changePercent: number;
  candles: MarketCandle[];
}

const KNOWN_ASSETS: Record<
  string,
  { name: string; exchange: string; assetClass: MarketAssetClass; geckoId?: string }
> = {
  BTC: { name: "Bitcoin", exchange: "Crypto Spot", assetClass: "crypto", geckoId: "bitcoin" },
  ETH: { name: "Ethereum", exchange: "Crypto Spot", assetClass: "crypto", geckoId: "ethereum" },
  SOL: { name: "Solana", exchange: "Crypto Spot", assetClass: "crypto", geckoId: "solana" },
  USDC: { name: "USD Coin", exchange: "Circle Arc", assetClass: "crypto", geckoId: "usd-coin" },
  AAPL: { name: "Apple Inc.", exchange: "NASDAQ", assetClass: "stock" },
  NVDA: { name: "NVIDIA Corp.", exchange: "NASDAQ", assetClass: "stock" },
  SPY: { name: "SPDR S&P 500 ETF", exchange: "NYSE Arca", assetClass: "stock" },
  QQQ: { name: "Invesco QQQ Trust", exchange: "NASDAQ", assetClass: "stock" },
  SGOV: { name: "iShares 0-3 Month Treasury Bond ETF", exchange: "NYSE Arca", assetClass: "stock" },
  BND: { name: "Vanguard Total Bond Market ETF", exchange: "NASDAQ", assetClass: "stock" },
  VTI: { name: "Vanguard Total Stock Market ETF", exchange: "NYSE Arca", assetClass: "stock" }
};

function cacheTtlSeconds(range: MarketRange): number {
  return range === "1D" ? 30 : 300;
}

function rangeWindow(range: MarketRange): { seconds: number; steps: number; coinGeckoDays: string } {
  switch (range) {
    case "1D":
      return { seconds: 86_400, steps: 48, coinGeckoDays: "1" };
    case "1W":
      return { seconds: 7 * 86_400, steps: 56, coinGeckoDays: "7" };
    case "1M":
      return { seconds: 30 * 86_400, steps: 60, coinGeckoDays: "30" };
    case "3M":
      return { seconds: 90 * 86_400, steps: 90, coinGeckoDays: "90" };
    case "1Y":
      return { seconds: 365 * 86_400, steps: 104, coinGeckoDays: "365" };
  }
}

async function fetchLiveCryptoSeries(
  env: Env,
  symbol: string,
  meta: { name: string; exchange: string; geckoId: string },
  range: MarketRange
): Promise<MarketSeries | null> {
  const { coinGeckoDays } = rangeWindow(range);
  const url = `https://api.coingecko.com/api/v3/coins/${meta.geckoId}/market_chart?vs_currency=usd&days=${coinGeckoDays}`;
  const headers: Record<string, string> = { accept: "application/json" };
  if (env.COINGECKO_API_KEY) {
    headers["x-cg-demo-api-key"] = env.COINGECKO_API_KEY;
  }

  const res = await fetch(url, { headers });
  if (!res.ok) return null;

  const json = (await res.json()) as { prices?: [number, number][] };
  const raw = json.prices ?? [];
  if (raw.length < 2) return null;

  const step = Math.max(1, Math.floor(raw.length / 64));
  const candles: MarketCandle[] = [];
  for (let i = 0; i < raw.length; i += step) {
    const [ms, price] = raw[i];
    candles.push({
      timestamp: Math.floor(ms / 1000),
      open: price,
      high: price,
      low: price,
      close: price,
      isMarketClosed: false
    });
  }
  const first = candles[0].close;
  const last = candles[candles.length - 1].close;
  const changePercent = first > 0 ? ((last - first) / first) * 100 : 0;

  return {
    symbol,
    name: meta.name,
    exchange: meta.exchange,
    assetClass: "crypto",
    currentPrice: last,
    changePercent,
    candles
  };
}

async function fetchLiveStockSeries(
  env: Env,
  symbol: string,
  meta: { name: string; exchange: string },
  range: MarketRange
): Promise<MarketSeries | null> {
  if (!env.FINNHUB_API_KEY) return null;

  const now = Math.floor(Date.now() / 1000);
  const { seconds } = rangeWindow(range);
  const resolution = range === "1D" ? "30" : range === "1W" ? "60" : "D";
  const url = `https://finnhub.io/api/v1/stock/candle?symbol=${encodeURIComponent(
    symbol
  )}&resolution=${resolution}&from=${now - seconds}&to=${now}&token=${encodeURIComponent(
    env.FINNHUB_API_KEY
  )}`;

  const res = await fetch(url);
  if (!res.ok) return null;
  const json = (await res.json()) as {
    s?: string;
    t?: number[];
    o?: number[];
    h?: number[];
    l?: number[];
    c?: number[];
  };
  if (json.s !== "ok" || !json.t || !json.c || json.t.length < 2) return null;

  const candles: MarketCandle[] = json.t.map((ts, idx) => ({
    timestamp: ts,
    open: json.o?.[idx] ?? json.c![idx],
    high: json.h?.[idx] ?? json.c![idx],
    low: json.l?.[idx] ?? json.c![idx],
    close: json.c![idx],
    isMarketClosed: false
  }));

  const first = candles[0].close;
  const last = candles[candles.length - 1].close;
  return {
    symbol,
    name: meta.name,
    exchange: meta.exchange,
    assetClass: "stock",
    currentPrice: last,
    changePercent: first > 0 ? ((last - first) / first) * 100 : 0,
    candles
  };
}

export async function getMarketWatchlistSeries(
  env: Env,
  symbols: string[],
  range: MarketRange
): Promise<MarketSeries[]> {
  const uniqueSymbols = Array.from(
    new Set(symbols.map((s) => s.trim().toUpperCase()).filter(Boolean))
  ).slice(0, 12);

  const results: MarketSeries[] = [];

  for (const symbol of uniqueSymbols) {
    const cacheKey = `mkt:v1:${symbol}:${range}`;
    const cached = await env.MARKETS_KV.get<MarketSeries>(cacheKey, "json");
    if (cached) {
      results.push(cached);
      continue;
    }

    const meta = KNOWN_ASSETS[symbol] ?? {
      name: symbol,
      exchange: "NASDAQ",
      assetClass: "stock" as MarketAssetClass
    };

    let live: MarketSeries | null = null;
    if (meta.assetClass === "crypto" && meta.geckoId) {
      live = await fetchLiveCryptoSeries(
        env,
        symbol,
        { name: meta.name, exchange: meta.exchange, geckoId: meta.geckoId },
        range
      ).catch(() => null);
    } else if (meta.assetClass === "stock") {
      live = await fetchLiveStockSeries(env, symbol, meta, range).catch(() => null);
    }

    if (live) {
      await env.MARKETS_KV.put(cacheKey, JSON.stringify(live), {
        expirationTtl: cacheTtlSeconds(range)
      });
      results.push(live);
    }
  }

  return results;
}
