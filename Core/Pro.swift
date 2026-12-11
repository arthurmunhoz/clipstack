import Foundation
#if !APP_EXTENSION
import StoreKit
#endif

/// ClipStack Pro: a one-time purchase that removes the free history limit. iCloud sync is free for
/// everyone (App Review guideline 4.10: no charging for built-in capabilities).
/// The flag is cached in SharedDefaults so extensions (which can't use StoreKit) can read it;
/// the app refreshes it from StoreKit on every launch.
enum Pro {
    static let productID = "com.bluedevils.clipstack.pro"
    /// How many recent items the free version shows in "All" (and searches).
    static let freeLimit = 25
    static let unlockedKey = "proUnlocked"

    static var isUnlocked: Bool { SharedDefaults.store.bool(forKey: unlockedKey) }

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
    @Published private(set) var product: Product?
    @Published private(set) var busy = false
    @Published var lastError: String?

    /// Localized price ("$3.99", "R$ 15,90"); nil until the product loads.
    var price: String? { product?.displayPrice }

    private var updates: Task<Void, Never>?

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
    }

    func loadProduct() async {
        do {
            product = try await Product.products(for: [Pro.productID]).first
        } catch {
            NSLog("ClipStack Pro: product load failed: \(error.localizedDescription)")
        }
    }

    func refresh() async {
        var owned = false
        for await result in Transaction.currentEntitlements {
            guard case .verified(let t) = result, t.revocationDate == nil else { continue }
            if t.productID == Pro.productID { owned = true }
        }
        #if DEBUG
        // Store screenshots: show the unlocked state in the simulator, where there is no purchase.
        if ProcessInfo.processInfo.environment["CLIPSTACK_DEMO_PRO"] != nil { owned = true }
        #endif
        setUnlocked(owned)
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
    }
}
#endif
