//
//  SaltTips.swift
//  Salt
//
//  Sequential TipKit tips guiding newcomers across Salt's Home screen,
//  ending on the Add Wallet button. Every tip offers "Learn More..."
//  opening an expandable medium-to-large Lesson sheet.
//

import SwiftUI
import TipKit

struct BalanceNetWorthTip: Tip {
    var id: String { "salt.tip.balanceNetWorth" }

    var title: Text {
        Text("Your Abstracted Net Worth")
    }

    var message: Text? {
        Text("Tap your balance anytime to split liquid cash & stablecoins from long-term investments. In Simple Mode, practice with simulated UBI.")
    }

    var image: Image? {
        Image(systemName: "chart.pie.fill")
    }

    var actions: [Action] {
        Action(id: "learn-more", title: "Learn More…")
        Action(id: "next-step", title: "Next")
    }

    var rules: [Rule] {
        #Rule(SaltTipParameters.$onboardingCompleted) { $0 == true }
        #Rule(SaltTipParameters.$activeTourStep) { $0 == 1 }
        #Rule(SaltTipParameters.$isSheetSuspended) { $0 == false }
    }
}

struct WalletActionsTip: Tip {
    var id: String { "salt.tip.walletActions" }

    var title: Text {
        Text("Pay, Receive & Add Funds")
    }

    var message: Text? {
        Text("Use one unified bar to send or request Bitcoin, Ethereum, 0-gas Stablecoins, or Cashu eCash checks.")
    }

    var image: Image? {
        Image(systemName: "arrow.left.arrow.right.circle.fill")
    }

    var actions: [Action] {
        Action(id: "learn-more", title: "Learn More…")
        Action(id: "next-step", title: "Next")
    }

    var rules: [Rule] {
        #Rule(SaltTipParameters.$onboardingCompleted) { $0 == true }
        #Rule(SaltTipParameters.$activeTourStep) { $0 == 2 }
        #Rule(SaltTipParameters.$isSheetSuspended) { $0 == false }
    }
}

struct WatchlistMarketsTip: Tip {
    var id: String { "salt.tip.watchlistMarkets" }

    var title: Text {
        Text("Compare Stocks, ETFs & Crypto")
    }

    var message: Text? {
        Text("Compare traditional equities, Treasury ETFs, and crypto on one normalized chart—built for calm utility, not hype.")
    }

    var image: Image? {
        Image(systemName: "chart.xyaxis.line")
    }

    var actions: [Action] {
        Action(id: "learn-more", title: "Learn More…")
        Action(id: "next-step", title: "Next")
    }

    var rules: [Rule] {
        #Rule(SaltTipParameters.$onboardingCompleted) { $0 == true }
        #Rule(SaltTipParameters.$activeTourStep) { $0 == 3 }
        #Rule(SaltTipParameters.$isSheetSuspended) { $0 == false }
    }
}

struct MultiRailVaultTip: Tip {
    var id: String { "salt.tip.multiRailVault" }

    var title: Text {
        Text("Bitcoin & Cashu eCash")
    }

    var message: Text? {
        Text("Keep long-term savings in Bitcoin and carry private Cashu eCash for instant taps and NTAG215 money orders.")
    }

    var image: Image? {
        Image(systemName: "bitcoinsign.circle.fill")
    }

    var actions: [Action] {
        Action(id: "learn-more", title: "Learn More…")
        Action(id: "next-step", title: "Next")
    }

    var rules: [Rule] {
        #Rule(SaltTipParameters.$onboardingCompleted) { $0 == true }
        #Rule(SaltTipParameters.$activeTourStep) { $0 == 4 }
        #Rule(SaltTipParameters.$isSheetSuspended) { $0 == false }
    }
}

struct PortfolioEducationTip: Tip {
    var id: String { "salt.tip.portfolioEducation" }

    var title: Text {
        Text("Master Your Digital Portfolio")
    }

    var message: Text? {
        Text("Learn blockchain, Bitcoin, coins vs. tokens vs. NFTs vs. eCash, and how they work alongside US Treasury dollars.")
    }

    var image: Image? {
        Image(systemName: "books.vertical.fill")
    }

    var actions: [Action] {
        Action(id: "learn-more", title: "Learn More…")
        Action(id: "next-step", title: "Next")
    }

    var rules: [Rule] {
        #Rule(SaltTipParameters.$onboardingCompleted) { $0 == true }
        #Rule(SaltTipParameters.$activeTourStep) { $0 == 5 }
        #Rule(SaltTipParameters.$isSheetSuspended) { $0 == false }
    }
}

struct GalleryMedalsTip: Tip {
    var id: String { "salt.tip.galleryMedals" }

    var title: Text {
        Text("Media Vault & NFT Medals")
    }

    var message: Text? {
        Text("Complete free lessons to earn Salt Points and redeem verifiable NFT Medals that live right here in your Gallery.")
    }

    var image: Image? {
        Image(systemName: "medal.fill")
    }

    var actions: [Action] {
        Action(id: "learn-more", title: "Learn More…")
        Action(id: "next-step", title: "Next")
    }

    var rules: [Rule] {
        #Rule(SaltTipParameters.$onboardingCompleted) { $0 == true }
        #Rule(SaltTipParameters.$activeTourStep) { $0 == 6 }
        #Rule(SaltTipParameters.$isSheetSuspended) { $0 == false }
    }
}

struct AddWalletFinalTip: Tip {
    var id: String { "salt.tip.addWalletFinal" }

    var title: Text {
        Text("Add Your First Wallet")
    }

    var message: Text? {
        Text("Track any Ethereum address or ENS name in read-only mode, or stay in Simple Mode to practice with simulated UBI first.")
    }

    var image: Image? {
        Image(systemName: "plus.circle.fill")
    }

    var actions: [Action] {
        Action(id: "learn-more", title: "Learn More…")
        Action(id: "add-wallet", title: "Add Wallet")
    }

    var rules: [Rule] {
        #Rule(SaltTipParameters.$onboardingCompleted) { $0 == true }
        #Rule(SaltTipParameters.$activeTourStep) { $0 == 7 }
        #Rule(SaltTipParameters.$isSheetSuspended) { $0 == false }
    }
}
