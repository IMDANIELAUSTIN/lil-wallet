//
//  SaltCurriculumCatalog.swift
//  Salt
//
//  Free, consistent-allegory curriculum ("The Salt Harbor & The Civic Ledger")
//  teaching the evolution of money, intrinsic utility vs. speculation, and how
//  traditional finance & open cryptographic rails interoperate.
//

import Foundation

enum SaltCurriculumCatalog {
    static let portfolioLessonID = "portfolio-foundations"

    static let allLessons: [SaltLesson] = [
        portfolioFoundationsLesson,
        evolutionOfMoneyLesson,
        digitalRailsLesson,
        assetClassesUtilityLesson,
        sovereignSecurityECashLesson,
        nftsDeedsMedalsLesson,
        firstWalletReadinessLesson
    ]

    static let allMedals: [SaltMedalDefinition] = [
        SaltMedalDefinition(
            id: "medal-harbor-apprentice",
            title: "Harbor Apprentice",
            subtitle: "First Principles of Value",
            symbolName: "anchor.circle.fill",
            primaryHex: "#1E3A5F",
            secondaryHex: "#3B82F6",
            pointCost: 100,
            requiredLessonIDs: [],
            tier: .bronze,
            description: "Awarded for completing Salt onboarding and beginning your structured journey into digital finance."
        ),
        SaltMedalDefinition(
            id: "medal-civic-ledger",
            title: "Civic Ledger Scholar",
            subtitle: "Portfolio & Blockchain Mastery",
            symbolName: "books.vertical.circle.fill",
            primaryHex: "#312E81",
            secondaryHex: "#6366F1",
            pointCost: 200,
            requiredLessonIDs: [portfolioLessonID],
            tier: .silver,
            description: "Awarded for mastering blockchain ledgers, Bitcoin custody, Coin vs. Token vs. NFT vs. eCash, and fiat interoperability."
        ),
        SaltMedalDefinition(
            id: "medal-sound-money",
            title: "Sound Money Steward",
            subtitle: "Bitcoin, Stablecoins & eCash",
            symbolName: "bitcoinsign.circle.fill",
            primaryHex: "#7C2D12",
            secondaryHex: "#F59E0B",
            pointCost: 300,
            requiredLessonIDs: ["digital-rails-payments", "sovereign-security-ecash"],
            tier: .gold,
            description: "Awarded for understanding neutral settlement, 0-gas stablecoin rails, and private Cashu eCash."
        ),
        SaltMedalDefinition(
            id: "medal-utilitarian-architect",
            title: "Utilitarian Architect",
            subtitle: "Balanced Cross-Asset Planner",
            symbolName: "building.columns.circle.fill",
            primaryHex: "#111827",
            secondaryHex: "#10B981",
            pointCost: 450,
            requiredLessonIDs: ["asset-classes-utility"],
            tier: .obsidian,
            description: "Awarded for building long-term, utility-driven allocations across Bonds, ETFs, Equities, and Crypto."
        )
    ]

    static func lesson(id: String) -> SaltLesson? {
        allLessons.first { $0.id == id }
    }

    static func lesson(forAboutTopic topic: WalletAboutDetailView.Topic) -> SaltLesson {
        switch topic {
        case .cashu, .nuts:
            return sovereignSecurityECashLesson
        case .bitcoin, .bitcoinCore:
            return portfolioFoundationsLesson
        case .stablecoins:
            return digitalRailsLesson
        case .ethereum:
            return nftsDeedsMedalsLesson
        }
    }

    // MARK: - 1. Flagship Portfolio Lesson (4 Chapters)

    static let portfolioFoundationsLesson = SaltLesson(
        id: portfolioLessonID,
        title: "Your Digital Portfolio Foundations",
        subtitle: "Blockchain, Bitcoin, Coins vs. Tokens vs. NFTs vs. eCash, and how open rails complement US Treasury dollars.",
        track: .foundations,
        readingMinutes: 6,
        pointReward: 150,
        symbolName: "books.vertical.fill",
        accentAppColor: .indigo,
        allegoryBanner: "In the Salt Harbor, merchants originally traded pure salt—an asset with real intrinsic utility. Over centuries, the Harbor evolved from salt sacks to paper receipts, to Treasury-backed currency, and finally to a public Civic Ledger anyone can verify.",
        keyTakeaways: [
            "A blockchain is a shared, tamper-evident Civic Ledger—no single gatekeeper can silently rewrite history.",
            "Bitcoin is scarce digital commodity money (21M cap, 100M sats per BTC) designed for neutral settlement and patient self-custody.",
            "Coins, Tokens, NFTs, and Cashu eCash each serve distinct jobs—higher real-world utility creates wider trust and stronger value.",
            "US Treasury dollars and open crypto rails solve different problems and interoperate to give everyday people more resilience."
        ],
        chapters: [
            SaltLessonChapter(
                id: "pf-ch1",
                number: 1,
                title: "What Is Blockchain Technology?",
                summary: "How a shared public ledger replaces fragile single-operator spreadsheets with cryptographic proof.",
                paragraphs: [
                    "Imagine a busy harbor town where every dockside trade used to be written inside one private merchant's notebook. As long as that bookkeeper was honest and awake, trade ran smoothly—but if the notebook burned or a clerk altered a number, nobody could prove what happened.",
                    "A blockchain solves this by turning that private notebook into a Civic Ledger mirrored simultaneously across thousands of independent nodes. Transactions are bundled into chronological 'blocks,' and each block is sealed with a cryptographic hash (like a digital wax seal) that mathematically depends on the block before it.",
                    "Because every participant can independently verify the math, no single company or intermediary can quietly counterfeit balances or freeze the entire ledger. Utility comes first: a ledger is valuable precisely because people can rely on it to settle agreements fairly, 24 hours a day."
                ],
                harborAllegory: "The Civic Ledger stands in the center of the Salt Harbor square: every ship captain holds an identical copy, and each new page is stamped with a wax seal derived from the previous page.",
                comparisonRows: [],
                utilitarianTakeaway: "Choose networks with proven security, transparent rules, and real settlement utility—not hype."
            ),
            SaltLessonChapter(
                id: "pf-ch2",
                number: 2,
                title: "What Is Bitcoin — and How to Buy, Secure & Spend It?",
                summary: "Understanding digital scarcity, disciplined accumulation, self-custody, and practical everyday spending.",
                paragraphs: [
                    "Bitcoin is the first decentralized monetary network built on a public blockchain. Its supply is strictly capped at 21 million BTC, divisible into 100 million smaller units called satoshis ('sats'). Just as salt ('salarium') earned its role in ancient trade through universal utility and predictable scarcity, Bitcoin earns trust through verifiable rules that no committee can dilute.",
                    "How to buy responsibly: Avoid get-rich-quick leverage or chasing sudden price spikes. Utilitarian savers treat Bitcoin as a long-term allocation—using steady, small, scheduled purchases (dollar-cost averaging) with money they do not need for next month's rent.",
                    "How to secure it: If you leave assets on an exchange, you hold an IOU. In self-custody, your private keys live inside your device's hardware Secure Enclave (never on a server). Back up recovery phrases offline on paper or steel, never share them with anyone, and double-check recipient addresses before signing.",
                    "How to spend it: In Salt, you can settle directly on-chain via BIP-21 QR codes, bridge into instant Lightning channels, or hold small amounts as private Cashu eCash for tap-to-pay and NTAG215 money orders."
                ],
                harborAllegory: "Bitcoin is the Harbor's standard gold-grade salt bar: verifiable by weight on any dock, impossible to counterfeit, and easy to split into tiny pinches (satoshis) when needed.",
                comparisonRows: [],
                utilitarianTakeaway: "Never gamble with borrowed funds. Secure your keys first, size positions calmly, and match your custody tier to your balance."
            ),
            SaltLessonChapter(
                id: "pf-ch3",
                number: 3,
                title: "Coin vs. Token vs. NFT vs. eCash",
                summary: "Four distinct digital instruments—and why mixing up their roles leads to poor decisions.",
                paragraphs: [
                    "Newcomers often hear every crypto asset called a 'coin,' but each instrument in Salt carries a different technical design and real-world job. Understanding the difference protects you from paying inflated prices for niche assets that lack broad utility.",
                    "A Coin (like BTC or ETH) is the native fuel and settlement asset of its own blockchain. A Token (like USDC or ENS) is issued by a smart contract on top of an existing blockchain—USDC inherits Ethereum or Base's security while representing a 1:1 US dollar reserve.",
                    "An NFT (Non-Fungible Token) is a unique, numbered digital deed—ideal for playable media rights, event tickets, or your earned Salt Academy Medals, not lottery-ticket speculation. Finally, Cashu eCash is blind-signed digital pocket cash backed by Bitcoin satoshis: instant, private, and capable of working even offline via NFC cards."
                ],
                harborAllegory: "In the Harbor: Coins are the native harbor currency; Tokens are standardized warehouse receipts on the docks; NFTs are unique ship deeds and merit medals; eCash is sealed pocket change you can hand over privately.",
                comparisonRows: [
                    SaltComparisonRow(id: "row-coin", label: "Coin (Native Asset)", harborRole: "Harbor Standard Currency", utilityScope: "Broadest — secures & pays network fees", example: "Bitcoin (BTC), Ether (ETH)"),
                    SaltComparisonRow(id: "row-token", label: "Token (Smart Contract)", harborRole: "Standardized Dock Receipt", utilityScope: "Depends on backing & protocol utility", example: "USD Coin (USDC), ENS"),
                    SaltComparisonRow(id: "row-nft", label: "NFT (Unique Deed)", harborRole: "Numbered Ship Deed / Medal", utilityScope: "Niche — provenance, media & credentials", example: "Salt Academy Medal, Media NFT"),
                    SaltComparisonRow(id: "row-ecash", label: "Cashu eCash (Bearer)", harborRole: "Sealed Pocket Coinage", utilityScope: "High payment utility — private & instant", example: "Cashu sats, NTAG215 Checks")
                ],
                utilitarianTakeaway: "Broad utility (dollars, neutral settlement) supports store-of-value demand; niche deeds (NFTs) derive value from specific access or provenance."
            ),
            SaltLessonChapter(
                id: "pf-ch4",
                number: 4,
                title: "Why Does This Matter If the US Treasury Already Prints Dollars?",
                summary: "An honest look at what sovereign fiat does well—and where open cryptographic rails fill real gaps.",
                paragraphs: [
                    "It is a fair question: the US dollar, issued by the US Treasury and managed alongside the Federal Reserve, is the world's primary reserve currency. It excels at daily commerce, tax settlement, deep credit markets, and consumer protections like FDIC insurance and chargebacks.",
                    "Yet traditional money still has real constraints. Over decades, expanding currency supply steadily erodes purchasing power for savers holding idle cash. International bank wires can take days, cost high fees, and stall on weekends or holidays. And billions of people outside stable currency zones face steep local inflation or limited banking access.",
                    "Open crypto rails do not need to 'destroy' the dollar to be useful—they interoperate with it. Regulated stablecoins like USDC bring the stability of the US Treasury dollar onto 24/7 global software rails with near-zero gas fees, while Bitcoin provides a neutral, rules-based store of value outside any single issuer's policy. Together, traditional finance and digital assets give you a resilient, diversified toolkit."
                ],
                harborAllegory: "The Harbor thrives because both the Royal Treasury's charted banks and the open Civic Ledger docks connect to the same piers—letting ships carry whichever cargo fits the voyage.",
                comparisonRows: [],
                utilitarianTakeaway: "Keep emergency cash and Treasuries for near-term stability; use open rails for global settlement, self-custody, and long-term diversification."
            )
        ],
        quiz: [
            SaltQuizQuestion(
                id: "pf-q1",
                prompt: "What makes a blockchain's Civic Ledger resistant to silent tampering?",
                options: [
                    "A single administrator checks passwords every Friday",
                    "Independent nodes verify blocks linked by cryptographic hashes",
                    "Balances are hidden in private spreadsheets"
                ],
                correctIndex: 1,
                explanation: "Each block's hash depends on the previous block, and thousands of independent nodes verify the shared rules."
            ),
            SaltQuizQuestion(
                id: "pf-q2",
                prompt: "Which asset is blind-signed bearer digital pocket cash designed for private, instant transfers?",
                options: ["Cashu eCash", "An ERC-721 NFT", "A Treasury Bond ETF"],
                correctIndex: 0,
                explanation: "Cashu eCash uses Chaumian blind signatures so transfers are private, instant, and even work over NTAG215 NFC cards."
            ),
            SaltQuizQuestion(
                id: "pf-q3",
                prompt: "Why do regulated stablecoins and Bitcoin complement US Treasury dollars?",
                options: [
                    "They guarantee overnight 100x returns",
                    "Stablecoins bring 24/7 programmable dollar settlement while Bitcoin offers neutral, capped-supply resilience",
                    "They replace FDIC insurance on checking accounts"
                ],
                correctIndex: 1,
                explanation: "Traditional finance excels at consumer protections and liquidity, while open rails add 24/7 settlement and rules-based scarcity."
            )
        ]
    )

    // MARK: - 2. Evolution of Money & Intrinsic Value (Balance Header Tip)

    static let evolutionOfMoneyLesson = SaltLesson(
        id: "evolution-of-money",
        title: "The Evolution of Money & Intrinsic Value",
        subtitle: "From commodity salt to Treasury fiat, electronic banking, and open crypto—and why utility drives value.",
        track: .foundations,
        readingMinutes: 4,
        pointReward: 100,
        symbolName: "chart.pie.fill",
        accentAppColor: .blue,
        allegoryBanner: "Why is this app named Salt? Roman soldiers received 'salarium'—salt allowances—because salt preserved food for everyone. Useful things earn wide audiences; wide audiences build durable value.",
        keyTakeaways: [
            "Money evolved across 5 stages: Commodity → Warehouse Receipts → Sovereign Fiat → Digital Banking → Open Crypto.",
            "Intrinsic utility attracts a broad audience; niche assets with narrow utility should never be confused with core stores of value.",
            "Your Salt Balance unifies all these layers into one Abstracted Net Worth."
        ],
        chapters: [
            SaltLessonChapter(
                id: "em-ch1",
                number: 1,
                title: "Five Eras of Money",
                summary: "How human societies upgraded money whenever trade outgrew the previous tool.",
                paragraphs: [
                    "Every monetary upgrade solved a practical bottleneck. Commodity money (salt, gold) carried undeniable intrinsic utility, but hauling heavy bars across oceans was slow. Paper receipts solved portability, though they required trusting the vault keeper.",
                    "Sovereign fiat uncoupled currency from physical vaults so modern economies could scale credit and respond to crises. Electronic banking made balances move at the speed of databases—yet those databases remained closed silos operating on banking hours.",
                    "Open crypto completes the arc: programmable, 24/7 digital assets that interoperate directly with traditional bank accounts and brokerage securities."
                ],
                harborAllegory: "Each generation of Salt Harbor traders kept what worked from the last era—upgrading from salt wagons to paper bills, telegraph wires, and finally open digital docks.",
                comparisonRows: [],
                utilitarianTakeaway: "Understand what problem each monetary layer solves before allocating your savings."
            ),
            SaltLessonChapter(
                id: "em-ch2",
                number: 2,
                title: "Intrinsic Utility & Audience Size",
                summary: "Why durable value grows from real-world usefulness rather than hype.",
                paragraphs: [
                    "An asset's resilience as a store of value tracks its real utility and the breadth of people who need it. Broadly useful assets—Treasury bills for predictable yield, diversified ETFs for global business growth, USDC for instant dollar payments, Bitcoin for neutral settlement—serve millions of practical use cases.",
                    "By contrast, obscure tokens or speculative collectibles with narrow utility depend on fleeting attention. Salt's education and paper-trading tools are designed to help you evaluate utility calmly rather than chase viral noise."
                ],
                harborAllegory: "Fresh water and salt serve every ship in the Harbor; a gilded figurehead only appeals to one collector on a sunny afternoon.",
                comparisonRows: [],
                utilitarianTakeaway: "Anchor your core net worth in high-utility assets; keep experimental or niche holdings small and deliberate."
            )
        ],
        quiz: [
            SaltQuizQuestion(
                id: "em-q1",
                prompt: "What generally makes a digital or traditional asset a more durable store of value?",
                options: [
                    "Higher intrinsic utility serving a wider audience",
                    "A louder social media trend",
                    "Higher leverage and rapid price swings"
                ],
                correctIndex: 0,
                explanation: "Durable value follows real utility and broad adoption, not short-term speculation."
            )
        ]
    )

    // MARK: - 3. Digital Rails (Wallet Actions Tip)

    static let digitalRailsLesson = SaltLesson(
        id: "digital-rails-payments",
        title: "Digital Rails: Bitcoin, Stablecoins & eCash",
        subtitle: "Picking the right rail for everyday payments, cross-chain transfers, and long-term savings.",
        track: .digitalRails,
        readingMinutes: 4,
        pointReward: 100,
        symbolName: "arrow.left.arrow.right.circle.fill",
        accentAppColor: .green,
        allegoryBanner: "The Salt Harbor uses wide cargo ships for heavy reserves, express ferries for exact dollar invoices, and sealed courier pouches for private pocket change.",
        keyTakeaways: [
            "Unified Stablecoins (USDC/EURC) offer 0-gas, 1:1 fiat-pegged settlement across chains.",
            "Bitcoin settles final, neutral value globally without needing a central bank.",
            "Cashu eCash delivers instant, private bearer payments—even offline over NFC."
        ],
        chapters: [
            SaltLessonChapter(
                id: "dr-ch1",
                number: 1,
                title: "Matching the Rail to the Task",
                summary: "How Pay, QR Receive, and Add Funds route across Bitcoin, Ethereum/USDC, and Cashu.",
                paragraphs: [
                    "You wouldn't pay for coffee with a real-estate deed, and you wouldn't ship a house in an envelope. Digital finance works best when each rail handles what it does best.",
                    "Use Unified Stablecoins (USDC/EURC) when you want price stability and gas-sponsored transfers across Base, Ethereum, and Arc. Use Bitcoin when you want censorship-resistant final settlement. Use Cashu eCash when you want instant, private pocket spending."
                ],
                harborAllegory: "One pier handles bulk freight (Bitcoin), another handles exact Treasury-pegged cargo (USDC), and the courier lane handles sealed pocket pouches (Cashu).",
                comparisonRows: [],
                utilitarianTakeaway: "Choose the rail based on stability, privacy, and fee needs—not tribalism."
            )
        ],
        quiz: [
            SaltQuizQuestion(
                id: "dr-q1",
                prompt: "Which rail in Salt is best suited for sending an exact $50 invoice without price volatility or gas fees?",
                options: ["Unified Stablecoins (USDC)", "A speculative NFT", "Physical mail"],
                correctIndex: 0,
                explanation: "USDC is pegged 1:1 to the US dollar and supports gas-sponsored transfers through Salt's unified relay."
            )
        ]
    )

    // MARK: - 4. Cross-Asset Utility (Watchlist Tip)

    static let assetClassesUtilityLesson = SaltLesson(
        id: "asset-classes-utility",
        title: "Stocks, ETFs, Bonds, Crypto & NFTs",
        subtitle: "How traditional and digital asset classes differ in utility, risk, and role inside a balanced life.",
        track: .crossAssetUtility,
        readingMinutes: 5,
        pointReward: 120,
        symbolName: "chart.xyaxis.line",
        accentAppColor: .orange,
        allegoryBanner: "A seaworthy fleet never sails with only one kind of sail. Bonds steady the hull, broad ETFs catch steady trade winds, and digital assets chart new routes.",
        keyTakeaways: [
            "Treasury Bonds & Money Market ETFs (SGOV, BND) prioritize capital stability and predictable yield.",
            "Broad Index ETFs (SPY, VTI) spread ownership across hundreds of productive businesses.",
            "Individual Stocks & Crypto carry higher upside and higher volatility—size them thoughtfully."
        ],
        chapters: [
            SaltLessonChapter(
                id: "ac-ch1",
                number: 1,
                title: "Every Asset Has a Job",
                summary: "Comparing Stocks, ETFs, Bonds, Crypto, and NFTs without a gambler's mindset.",
                paragraphs: [
                    "Investing is not a slot machine—it is matching capital to real economic utility. Treasury Bonds and short-duration bond ETFs (like SGOV or BND) act as your Harbor ballast: steady cash flows with low day-to-day swings.",
                    "Broad Index ETFs (like VTI or SPY) let you own a slice of hundreds of real companies building products and earnings, removing single-company risk. Individual stocks (AAPL, MSFT) let you lean into specific businesses you understand deeply.",
                    "Crypto assets (BTC, ETH) represent open settlement infrastructure, while NFTs act as verifiable digital deeds. Comparing all of them side-by-side in Salt's Unified Watchlist helps you see risk and return clearly."
                ],
                harborAllegory: "Ballast stones (Bonds), merchant fleet shares (ETFs), flagship vessels (Stocks), and open-sea navigation charts (Crypto) each keep the Harbor prosperous.",
                comparisonRows: [
                    SaltComparisonRow(id: "ac-bond", label: "Bonds / Treasuries", harborRole: "Ship Ballast", utilityScope: "Steady income & capital preservation", example: "SGOV, BND"),
                    SaltComparisonRow(id: "ac-etf", label: "Broad ETFs", harborRole: "Diversified Fleet", utilityScope: "Broad market ownership, lower single-stock risk", example: "VTI, SPY, QQQ"),
                    SaltComparisonRow(id: "ac-stock", label: "Individual Stocks", harborRole: "Single Flagship", utilityScope: "Targeted equity ownership, higher variance", example: "AAPL, MSFT, NVDA"),
                    SaltComparisonRow(id: "ac-crypto", label: "Crypto Assets", harborRole: "Open Settlement Dock", utilityScope: "24/7 neutral value & programmable rails", example: "BTC, ETH, USDC")
                ],
                utilitarianTakeaway: "Use Salt's Simple Mode UBI simulator to practice building a balanced mix before committing real capital."
            )
        ],
        quiz: [
            SaltQuizQuestion(
                id: "ac-q1",
                prompt: "Which asset category is primarily designed as portfolio 'ballast' for stability and predictable yield?",
                options: ["Treasury & Bond ETFs (e.g., SGOV, BND)", "Meme tokens", "10x leveraged options"],
                correctIndex: 0,
                explanation: "Short-term Treasury and broad Bond ETFs dampen portfolio volatility and anchor liquidity."
            )
        ]
    )

    // MARK: - 5. Sovereign Security & Cashu eCash (Multi-Rail Card Tip)

    static let sovereignSecurityECashLesson = SaltLesson(
        id: "sovereign-security-ecash",
        title: "Self-Custody & Private eCash Checks",
        subtitle: "Protecting your keys with Secure Enclave hardware and using NTAG215 eCash money orders safely.",
        track: .digitalRails,
        readingMinutes: 4,
        pointReward: 100,
        symbolName: "lock.shield.fill",
        accentAppColor: .blue,
        allegoryBanner: "In the Harbor, you keep bulk reserves in a hardware vault and carry only modest spending cash in your NTAG215 courier pouch.",
        keyTakeaways: [
            "Salt keeps sensitive signing keys in Apple Secure Enclave—zero secrets ever touch our servers.",
            "P2PK eCash Checks lock funds to a specific recipient's public key.",
            "Only keep everyday spending amounts in hot eCash mints; keep long-term savings in cold or hardware-backed custody."
        ],
        chapters: [
            SaltLessonChapter(
                id: "ss-ch1",
                number: 1,
                title: "Tiered Security Habits",
                summary: "Practical security for beginners—without paranoia.",
                paragraphs: [
                    "Good security is layered like a ship's hull. Keep your long-term savings in hardware-backed custody, verify addresses before sending, and treat urgent 'act now or lose your account' messages as automatic scams.",
                    "When writing a physical NTAG215 eCash Check in Salt, P2PK locking ensures only your chosen Trusted Contact can claim the proofs—combining physical convenience with cryptographic safety."
                ],
                harborAllegory: "A sealed courier pouch with a wax signet only opens for the captain whose seal matches.",
                comparisonRows: [],
                utilitarianTakeaway: "Verify recipients, start with small test amounts, and never rush a transaction."
            )
        ],
        quiz: [
            SaltQuizQuestion(
                id: "ss-q1",
                prompt: "What does locking a Cashu eCash Check with P2PK do?",
                options: [
                    "Ensures only the intended recipient's key can claim the eCash proofs",
                    "Publishes your bank password online",
                    "Doubles the balance automatically"
                ],
                correctIndex: 0,
                explanation: "P2PK binds the eCash check to the recipient's public key so bystanders cannot sweep it."
            )
        ]
    )

    // MARK: - 6. NFTs, Digital Deeds & Medals (Gallery Tip)

    static let nftsDeedsMedalsLesson = SaltLesson(
        id: "nfts-deeds-medals",
        title: "Digital Deeds, Playable Media & Medals",
        subtitle: "Why NFTs work best as verifiable ownership records, media passes, and earned credentials.",
        track: .crossAssetUtility,
        readingMinutes: 3,
        pointReward: 100,
        symbolName: "medal.fill",
        accentAppColor: .purple,
        allegoryBanner: "In the Salt Harbor, a ship's deed proves who owns the vessel, and a Navigator's Medal proves which voyages you actually completed.",
        keyTakeaways: [
            "NFTs are unique digital records—great for media provenance, tickets, and earned Salt Medals.",
            "Unlike fungible currencies, niche collectibles lack deep liquidity—never treat them as guaranteed investments.",
            "You can redeem Salt Points from free lessons for verifiable NFT Medals right in your Gallery."
        ],
        chapters: [
            SaltLessonChapter(
                id: "nf-ch1",
                number: 1,
                title: "Utility Beyond Speculation",
                summary: "How Salt uses NFTs for playable media and educational credentials.",
                paragraphs: [
                    "During the 2021 hype cycle, many people mistook NFTs for lottery tickets. Stripped of hype, a non-fungible token is simply a verifiable digital deed on a public ledger.",
                    "In Salt, your Gallery holds playable audio/video releases and your earned Salt Academy Medals—proof of knowledge you earned through free study and practice, with optional on-chain minting whenever you connect a wallet."
                ],
                harborAllegory: "A Harbor Medal isn't bought to flip—it records the skills you proved on the water.",
                comparisonRows: [],
                utilitarianTakeaway: "Value NFTs for their concrete utility, provenance, or personal meaning—not speculative hype."
            )
        ],
        quiz: [
            SaltQuizQuestion(
                id: "nf-q1",
                prompt: "What is the healthiest utilitarian use case for an NFT?",
                options: [
                    "Verifiable digital deeds, playable media provenance, and earned credentials",
                    "Expecting guaranteed overnight resale profits",
                    "Replacing emergency cash savings"
                ],
                correctIndex: 0,
                explanation: "NFTs shine as verifiable deeds and credentials rather than speculative stores of value."
            )
        ]
    )

    // MARK: - 7. Adding Your First Wallet Safely (Final Tour Tip)

    static let firstWalletReadinessLesson = SaltLesson(
        id: "first-wallet-readiness",
        title: "Adding Your First Wallet Safely",
        subtitle: "Watch-only tracking, ENS names, and moving from Simple Mode to Advanced Mode at your own pace.",
        track: .foundations,
        readingMinutes: 3,
        pointReward: 100,
        symbolName: "plus.circle.fill",
        accentAppColor: .blue,
        allegoryBanner: "Before launching your own ship, you can chart existing vessels in the Harbor with a spyglass (watch-only) or practice in the training lagoon (Simple Mode).",
        keyTakeaways: [
            "You can add any Ethereum `0x...` address or `.eth` ENS name in read-only watch mode with zero risk.",
            "Simple Mode keeps your practice safe with simulated UBI cycles until you feel ready.",
            "When ready, toggle Advanced Mode in Settings to link real wallets and Plaid TradFi accounts."
        ],
        chapters: [
            SaltLessonChapter(
                id: "fw-ch1",
                number: 1,
                title: "Zero-Risk Ways to Start",
                summary: "How Add Wallet works in Salt.",
                paragraphs: [
                    "Tapping Add Wallet lets you enter any public Ethereum address or ENS name (like vitalik.eth) to observe real on-chain tokens, activity, and NFTs—without ever importing a private key.",
                    "Combined with Simple Mode's simulated UBI paper trading and Salt Academy Medals, you can learn the entire ecosystem hands-free before risking a single real dollar."
                ],
                harborAllegory: "A Harbor spyglass lets every apprentice study real ships in motion before taking the helm.",
                comparisonRows: [],
                utilitarianTakeaway: "Start with watch-only exploration and Simple Mode UBI practice; upgrade to live rails only when you understand each step."
            )
        ],
        quiz: [
            SaltQuizQuestion(
                id: "fw-q1",
                prompt: "Does adding a watch-only Ethereum address or ENS name expose your private keys?",
                options: [
                    "No—watch-only addresses only read public ledger balances",
                    "Yes—it shares your bank password",
                    "It immediately sends funds on mainnet"
                ],
                correctIndex: 0,
                explanation: "Watch-only addresses are completely read-only and never touch private keys."
            )
        ]
    )
}
