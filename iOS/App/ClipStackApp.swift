import Combine
import SwiftUI
import UIKit
import WidgetKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // CKSyncEngine listens for CloudKit pushes itself; the app just has to register for them.
        application.registerForRemoteNotifications()
        CloudSync.shared.start()
        Task { @MainActor in ProStore.shared.start() }
        return true
    }
}

@main
struct ClipStackApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var toast = ToastCenter()
    private let widgetRefresh = ClipStore.shared.$items
        .dropFirst()
        .debounce(for: .seconds(1), scheduler: RunLoop.main)

    var body: some Scene {
        WindowGroup {
            HistoryView()
                .environmentObject(toast)
                .onOpenURL(perform: open)
                .onReceive(widgetRefresh) { _ in WidgetCenter.shared.reloadAllTimelines() }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                // The keyboard, share extension and Shortcuts may have changed the database.
                ClipStore.shared.reload()
                CloudSync.shared.start()
                Task { await CloudSync.shared.syncNow() }
            case .background:
                WidgetCenter.shared.reloadAllTimelines()
            default:
                break
            }
        }
    }

    /// clipstack://copy/<uuid> (from the widget) copies that item.
    private func open(_ url: URL) {
        guard url.scheme == "clipstack", url.host == "copy" else { return }
        ClipStore.shared.reload()
        let uuid = url.lastPathComponent
        if let item = ClipStore.shared.item(uuid: uuid), Clipboard.copy(item) {
            toast.show("Copied", symbol: "checkmark.circle.fill")
        }
    }
}

/// Small "Copied" capsule at the bottom of the screen.
final class ToastCenter: ObservableObject {
    struct Message: Equatable { let text: String; let symbol: String; let id = UUID() }
    @Published private(set) var message: Message?
    private var hide: DispatchWorkItem?

    func show(_ text: String, symbol: String = "checkmark.circle.fill") {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(.spring(duration: 0.3)) { message = Message(text: text, symbol: symbol) }
        hide?.cancel()
        let work = DispatchWorkItem { [weak self] in withAnimation(.easeOut(duration: 0.25)) { self?.message = nil } }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: work)
    }
}

struct ToastView: View {
    let message: ToastCenter.Message
    var body: some View {
        Label(message.text, systemImage: message.symbol)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 18).padding(.vertical, 11)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
