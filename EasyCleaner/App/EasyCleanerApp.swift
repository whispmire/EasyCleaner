import SwiftUI

@main
struct EasyCleanerApp: App {
    @StateObject private var store = LibraryStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            switch store.auth {
            case .authorized, .limited:
                HomeView()
            case .notDetermined:
                OnboardingView()
            default:
                DeniedView()
            }
        }
        .task {
            if store.isAuthorized {
                await store.reload()
                if SelfTest.enabled { await SelfTest.run(store: store) }
            }
        }
        .onChange(of: scenePhase) { phase in
            guard phase == .active else { return }
            store.refreshAuthorization()
            Task { await store.reloadIfStale() }
        }
    }
}
