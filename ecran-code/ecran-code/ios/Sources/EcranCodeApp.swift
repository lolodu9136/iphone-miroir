import SwiftUI

@main
struct EcranCodeApp: App {
    @StateObject private var session = ShareSession()

    var body: some Scene {
        WindowGroup { ContentView(session: session) }
    }
}
