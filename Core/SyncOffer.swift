#if !APP_EXTENSION
import SwiftUI

/// What to show about iCloud sync when the user doesn't have Pro:
/// an offer to start the free trial, the days left in it, or an offer to buy Pro once it ended.
struct SyncOffer: View {
    /// Compact rows fit inside a list; the full card explains more.
    var compact = false
    @ObservedObject private var pro = ProStore.shared

    var body: some View {
        if pro.isUnlocked {
            EmptyView()
        } else if pro.canSync {
            HStack {
                Label("Free trial: \(pro.trialDaysLeft) day\(pro.trialDaysLeft == 1 ? "" : "s") of sync left",
                      systemImage: "clock")
                    .font(.subheadline)
                Spacer()
                Button(pro.busy ? "Opening App Store…" : "Unlock Pro") { Task { await pro.purchase() } }
                    .disabled(pro.busy)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Label(pro.trialUsed ? "Your free sync trial has ended" : "Sync your Mac and iPhone",
                      systemImage: pro.trialUsed ? "lock.icloud" : "icloud")
                    .font(.subheadline.weight(.semibold))
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    if pro.trialUsed {
                        Button(pro.busy ? "Opening App Store…" : "Unlock Pro") { Task { await pro.purchase() } }
                            .buttonStyle(.borderedProminent)
                            .disabled(pro.busy)
                    } else {
                        Button(pro.busy ? "Opening App Store…" : "Start Free Trial") { Task { await pro.startTrial() } }
                            .buttonStyle(.borderedProminent)
                            .disabled(pro.busy)
                    }
                    Spacer()
                    Button("Restore Purchase") { Task { await pro.restore() } }
                        .font(.footnote)
                        .disabled(pro.busy)
                }
                if let error = pro.lastError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
        }
    }

    private var price: String { pro.price ?? "$3.99" }

    private var message: String {
        if pro.trialUsed {
            return "Sync is part of ClipStack Pro: \(price), one time, no subscription. It also unlocks unlimited history."
        }
        if compact {
            return "Try iCloud sync free for \(Pro.trialDays) days. After that it's part of ClipStack Pro (\(price), one time)."
        }
        #if os(macOS)
        let what = "Everything you copy on this Mac shows up in the ClipStack iPhone app and keyboard, through your private iCloud. "
        #else
        let what = "Everything you copy on your Mac shows up here and in the ClipStack keyboard, through your private iCloud. "
        #endif
        return what + "Try it free for \(Pro.trialDays) days. After that, sync is part of ClipStack Pro: \(price), one time, no subscription."
    }
}
#endif
