import SwiftUI

/// Connection + notification settings.
struct SettingsView: View {
    @Environment(AppState.self) private var app

    @State private var urlString = ""
    @State private var token = ""
    @State private var threshold: Double = 25
    @State private var testResult: TestResult?
    @State private var testing = false

    enum TestResult { case ok, fail(String) }

    var body: some View {
        Form {
            Section("Home Assistant") {
                TextField("http://homeassistant.local:8123", text: $urlString)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                SecureField("Long-lived access token", text: $token)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button(testing ? "Testing…" : "Save & Test Connection") {
                    Task { await saveAndTest() }
                }
                .disabled(testing || urlString.isEmpty)
                switch testResult {
                case .ok:
                    Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                case .fail(let message):
                    Label(message, systemImage: "xmark.circle.fill").foregroundStyle(.red)
                case nil:
                    EmptyView()
                }
            }

            Section("Token") {
                Text("In Home Assistant: profile → Security → Long-Lived Access Tokens → Create. The token is stored only in this device's Keychain.")
                    .font(.footnote).foregroundStyle(.secondary)
                if KeychainStore.hasToken {
                    Button("Remove saved token", role: .destructive) {
                        KeychainStore.deleteToken()
                        token = ""
                        testResult = nil
                    }
                }
            }

            Section("Dry alert threshold") {
                VStack(alignment: .leading) {
                    Text("Alert when a plant drops below \(Int(threshold))%")
                    Slider(value: $threshold, in: 5...60, step: 5) { _ in
                        app.dryThreshold = threshold
                    }
                }
            }
        }
        .navigationTitle("Settings")
        .onAppear {
            urlString = app.client.baseURLString
            threshold = app.dryThreshold
        }
    }

    private func saveAndTest() async {
        testing = true
        testResult = nil
        defer { testing = false }

        app.client.baseURLString = urlString.trimmingCharacters(in: .whitespaces)
        if !token.isEmpty {
            KeychainStore.saveToken(token.trimmingCharacters(in: .whitespaces))
        }
        do {
            try await app.client.testConnection()
            testResult = .ok
            await app.refresh()
        } catch {
            testResult = .fail(error.localizedDescription)
        }
    }
}
