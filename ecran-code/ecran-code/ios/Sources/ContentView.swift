import SwiftUI

struct ContentView: View {
    @ObservedObject var session: ShareSession
    @AppStorage("server") private var server = ""
    @State private var code = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("000000", text: $code)
                        .keyboardType(.numberPad)
                        .font(.system(size: 40, weight: .bold, design: .monospaced))
                        .multilineTextAlignment(.center)
                        .accessibilityLabel("Code affiché par le navigateur")
                        .onChange(of: code) { _, new in
                            let clean = String(new.filter { $0.isASCII && $0.isNumber }.prefix(6))
                            if clean != new { code = clean }
                        }
                        .disabled(session.isActive)
                } header: {
                    Text("Code affiché par le navigateur")
                } footer: {
                    Text("Ne tape que le code d'un navigateur que tu connais : il verra tout ton écran, notifications comprises.")
                }

                Section {
                    if session.isActive {
                        Button("Arrêter le partage", role: .destructive) { session.stop() }
                    } else {
                        Button("Partager mon écran") { session.start(server: server, code: code) }
                            .disabled(code.count != 6 || server.isEmpty)
                    }
                } footer: {
                    Text(session.message)
                }

                Section("Adresse de ton serveur") {
                    TextField("https://mon-site.onrender.com", text: $server)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .disabled(session.isActive)
                }
            }
            .navigationTitle("Écran par code")
        }
    }
}
