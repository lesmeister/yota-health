import SwiftUI

@main
struct YotaHealthApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(model.ble)
                .environmentObject(model.service)
                .environmentObject(model.store)
        }
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            ConnectView()
                .tabItem { Label("Connect", systemImage: "bolt.horizontal.circle") }
            LiveView()
                .tabItem { Label("Live", systemImage: "gauge.with.dots.needle.67percent") }
            CodesView()
                .tabItem { Label("Codes", systemImage: "exclamationmark.triangle") }
            HealthView()
                .tabItem { Label("Health", systemImage: "heart.text.square") }
            GarageView()
                .tabItem { Label("Garage", systemImage: "wrench.and.screwdriver") }
        }
        .tint(.orange)
    }
}
