import SwiftUI

@main
struct BookSearchApp: App {
    @StateObject private var store = BookStore()
    @StateObject private var llm = LLMService.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(llm)
                .environment(\.layoutDirection, .rightToLeft)
        }
    }
}

struct ContentView: View {
    var body: some View {
        TabView {
            SearchView()
                .tabItem { Label("بحث", systemImage: "magnifyingglass") }
            LibraryView()
                .tabItem { Label("المكتبة", systemImage: "books.vertical") }
        }
    }
}
