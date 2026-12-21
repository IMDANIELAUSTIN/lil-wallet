# Salt

**Salt — Wallet for Crypto and Energy**

Salt is an Ethereum & digital asset wallet built with SwiftUI and Swift 6 for iOS 26.0 through iOS 27.

There are two main views:
- **Money**: Your tokens (ETH, USDC, ENS, etc.) and portfolio balance
- **Objects**: Your NFTs and on-chain digital objects

### Data & Integrations
- [Zerion](https://docs.zerion.io) & Ethereum JSON-RPC / CoinGecko (portfolio, transactions, tokens)
- [OpenSea](https://docs.opensea.io) (NFTs & digital objects)
- [ENS](https://ens.domains) (Ethereum Name Service resolution)

## FFmpeg & Open-Source Legal Notice

Salt bundles **FFmpeg 9.0.2** (LGPL v2.1 or later) and **FFmpegKitNext 9.0.2** (LGPL v3.0) as dynamic XCFrameworks (`CONFIG_GPL=0`, `CONFIG_NONFREE=0`, `CONFIG_VERSION3=1`) for media inspection, playback, and transcoding.

- **Corresponding Salt Source & Relinkable Releases:** Published alongside every binary release via [GitHub Releases](https://github.com/IMDANIELAUSTIN/lil-wallet/releases) and generated with [`Scripts/package-release-compliance.sh`](Scripts/package-release-compliance.sh).
- **Upstream Source Archives:** [FFmpeg 9.0.2 (`ffmpeg-9.0.2.tar.xz`)](https://ffmpeg.org/releases/ffmpeg-9.0.2.tar.xz) · [FFmpegKitNext 9.0.2](https://github.com/arthenica/ffmpeg-kit-next/tree/v9.0.2)
- **Compliance & Relinking Docs:** [`NOTICE.md`](Documentation/FFmpegCompliance/NOTICE.md) · [`BUILD-AND-SOURCE.md`](Documentation/FFmpegCompliance/BUILD-AND-SOURCE.md) · [`RELINKING.md`](Documentation/FFmpegCompliance/RELINKING.md) · [`RELEASE-CHECKLIST.md`](Documentation/FFmpegCompliance/RELEASE-CHECKLIST.md)
- **Official FFmpeg Compliance Checklist:** [https://ffmpeg.org/legal.html](https://ffmpeg.org/legal.html)

Salt does not prohibit reverse engineering when needed to debug modifications to LGPL-covered libraries.

> This implementation supports compliance but is not a substitute for jurisdiction-specific legal review.
