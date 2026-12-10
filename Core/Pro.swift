import Foundation
#if !APP_EXTENSION
import StoreKit
#endif

/// ClipStack Pro: a one-time purchase that removes the free history limit and turns on iCloud sync.
/// Sync can be tried free for 14 days through a $0 "14-day Trial" purchase (App Review guideline 3.1.1);
/// its purchase date, kept by the App Store, is when the trial started, so reinstalling doesn't reset it.
/// Both flags are cached in SharedDefaults so extensions (which can't use StoreKit) can read them;
/// the app refreshes them from StoreKit on every launch.
enum Pro {
    static let productID = "com.bluedevils.clipstack.pro"
    static let trialProductID = "com.bluedevils.clipstack.trial14"
    static let trialDays = 14
    static let trialStartKey = "trialStart"
    /// How many recent items the free version shows in "All" (and searches).
    static let freeLimit = 25
    static let unlockedKey = "proUnlocked"

    static var isUnlocked: Bool { SharedDefaults.store.bool(forKey: unlockedKey) }

    /// When the free sync trial started; nil if it was never started.
    static var trialStart: Date? {
        let t = SharedDefaults.store.double(forKey: trialStartKey)
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }

    static var trialEnd: Date? { trialStart.map { $0.addingTimeInterval(Double(trialDays) * 86_400) } }

    static var trialActive: Bool { trialEnd.map { $0 > Date() } ?? false }

    /// iCloud sync is part of Pro, and of the free trial while it lasts.
    static var canSync: Bool { isUnlocked || trialActive }

    /// Recent items visible to the current user.
    static func visible(_ items: [ClipItem]) -> [ClipItem] {
        isUnlocked ? items : Array(items.prefix(freeLimit))
    }

    /// Items stored but hidden behind Pro.
    static func hiddenCount(_ items: [ClipItem]) -> Int {
        isUnlocked ? 0 : max(0, items.count - freeLimit)
    }
}

#if !APP_EXTENSION
@MainActor
final class ProStore: ObservableObject {
    static let shared = ProStore()

    @Published private(set) var isUnlocked = Pro.isUnlocked
    @Published private(set) var trialStart = Pro.trialStart
    @Published private(set) var canSync = Pro.canSync
    @Published private(set) var product: Product?
    @Published private(set) var trialProduct: Product?
    @Published private(set) var busy = false
    @Published var lastError: String?

    /// Localized price ("$3.99", "R$ 15,90"); nil until the product loads.
    var price: String? { product?.displayPrice }

    var trialUsed: Bool { trialStart != nil }

    /// Whole days left in the free trial (at least 1 while it's running).
    var trialDaysLeft: Int {
        guard let end = Pro.trialEnd else { return 0 }
        return max(1, Int((end.timeIntervalSinceNow / 86_400).rounded(.up)))
    }

    private var updates: Task<Void, Never>?
    private var expiryTimer: Timer?

    private init() {}

    /// Call once at launch: loads the product, refreshes the entitlement and listens for new transactions
    /// (purchases on another device, Family Sharing, refunds).
    func start() {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let t) = result { await t.finish() }
                await self?.refresh()
            }
        }
        Task {
            await loadProduct()
            await refresh()
        }
        // The trial can end while the app is open (the Mac app runs for days).
        expiryTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            Task { @MainActor in ProStore.shared.applyAccess() }
        }
    }

    func loadProduct() async {
        do {
            let products = try await Product.products(for: [Pro.productID, Pro.trialProductID])
            product = products.first { $0.id == Pro.productID }
            trialProduct = products.first { $0.id == Pro.trialProductID }
        } catch {
            NSLog("ClipStack Pro: product load failed: \(error.localizedDescription)")
        }
    }

    func refresh() async {
        var owned = false
        var trial: Date?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let t) = result, t.revocationDate == nil else { continue }
            if t.productID == Pro.productID { owned = true }
            if t.productID == Pro.trialProductID { trial = t.originalPurchaseDate }
        }
        // Keep a known start date if StoreKit can't see the trial right now (offline).
        if let trial { SharedDefaults.store.set(trial.timeIntervalSince1970, forKey: Pro.trialStartKey) }
        setUnlocked(owned)
    }

    /// Starts the free 14-day sync trial (a $0 purchase, so the App Store remembers it).
    func startTrial() async {
        lastError = nil
        if trialProduct == nil { await loadProduct() }
        guard let trialProduct else {
            lastError = "The App Store isn't available right now. Try again in a moment."
            return
        }
        busy = true
        defer { busy = false }
        do {
            if case .success(let result) = try await trialProduct.purchase(), case .verified(let t) = result {
                await t.finish()
                SharedDefaults.store.set(t.originalPurchaseDate.timeIntervalSince1970, forKey: Pro.trialStartKey)
                applyAccess()
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Re-reads the cached flags and starts or stops sync to match.
    func applyAccess() {
        trialStart = Pro.trialStart
        let allowed = Pro.canSync
        if canSync != allowed { canSync = allowed }
        CloudSync.shared.applyAccess()
    }

    func purchase() async {
        lastError = nil
        if product == nil { await loadProduct() }
        guard let product else {
            lastError = "The App Store isn't available right now. Try again in a moment."
            return
        }
        busy = true
        defer { busy = false }
        do {
            switch try await product.purchase() {
            case .success(let result):
                if case .verified(let t) = result {
                    await t.finish()
                    setUnlocked(true)
                }
            case .pending, .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    func restore() async {
        lastError = nil
        busy = true
        defer { busy = false }
        do { try await AppStore.sync() } catch { lastError = error.localizedDescription }
        await refresh()
        if !isUnlocked && lastError == nil { lastError = "No ClipStack Pro purchase was found for this Apple Account." }
    }

    private func setUnlocked(_ value: Bool) {
        SharedDefaults.store.set(value, forKey: Pro.unlockedKey)
        if isUnlocked != value {
            isUnlocked = value
            // Lists re-filter on store changes; nudge them so hidden items appear right away.
            ClipStore.shared.reload()
        }
        applyAccess()
    }
}
#endif
