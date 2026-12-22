import SwiftUI

@main
struct IPAModifierApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            TabView {
                NavigationStack { LibraryView() }
                    .tabItem { Label("Apps", systemImage: "square.grid.2x2") }
                NavigationStack { CertificatesView() }
                    .tabItem { Label("Certificates", systemImage: "checkmark.seal") }
            }
            .environmentObject(model)
            .overlay {
                if let status = model.busy {
                    ZStack {
                        Color.black.opacity(0.35).ignoresSafeArea()
                        ProgressView(status).padding(24)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    }
                }
            }
            .alert("IPA Modifier", isPresented: Binding(get: { model.message != nil },
                                                        set: { if !$0 { model.message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.message ?? "")
            }
            .onOpenURL { model.importIPA($0) }
        }
    }
}
