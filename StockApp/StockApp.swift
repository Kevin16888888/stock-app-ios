
import SwiftUI

@main
struct StockApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    var body: some View {
        TabView {
            DispositionView()
                .tabItem { Label("處置戰略", systemImage: "flame") }
            SearchView()
                .tabItem { Label("搜尋／自選", systemImage: "magnifyingglass") }
            AboutView()
                .tabItem { Label("說明", systemImage: "info.circle") }
        }
    }
}
