import SwiftUI

@main
struct HeronaCleanerApp: App {
    @StateObject private var store = LibraryStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(.light)
                .tint(Theme.ink)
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
        .alert("Включена защита галереи", isPresented: $store.showLockedAlert) {
            Button("Понятно", role: .cancel) {}
        } message: {
            Text("Ничего не изменено. Чтобы удалять и сжимать, выключите защиту на главном экране.")
        }
        .alert("Не удалось удалить", isPresented: Binding(get: { store.lastError != nil }, set: { if !$0 { store.lastError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.lastError ?? "")
        }
        .task {
            TempFiles.cleanUp()
            if SelfTest.enabled && !store.isAuthorized {
                await store.requestAccess()
                if !store.isAuthorized { SelfTest.writeFailure(auth: store.auth.rawValue) }
            }
            if store.isAuthorized {
                await store.reload()
                if SelfTest.enabled { await SelfTest.run(store: store) }
                #if targetEnvironment(simulator)
                await TestLibrary.runIfAsked(store: store)
                #endif
            }
        }
        .onChange(of: scenePhase) { phase in
            guard phase == .active else { return }
            store.refreshAuthorization()
            Task { await store.reloadIfStale() }
        }
    }
}
