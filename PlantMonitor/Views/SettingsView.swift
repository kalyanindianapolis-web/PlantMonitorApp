import SwiftUI

/// Connection + notification settings.
struct SettingsView: View {
    @Environment(AppState.self) private var app

    @State private var urlString = ""
    @State private var anonKey = ""
    @State private var threshold: Double = AppSettings.defaultDryThreshold
    @State private var testResult: TestResult?
    @State private var testing = false

    @State private var showSignIn = false
    @State private var signInEmail = ""
    @State private var signInPassword = ""
    @State private var isSigningIn = false
    @State private var signInError: String?

    enum TestResult { case ok, fail(String) }

    var body: some View {
        Form {
            Section("Account") {
                if app.auth.isSignedIn {
                    Text(app.auth.email ?? "Signed in")
                        .foregroundStyle(.secondary)
                    Button("Sign Out", role: .destructive) {
                        app.auth.signOut()
                    }
                } else {
                    Text("Sign in to control thermostats. Readings work without an account.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Sign In") {
                        showSignIn = true
                    }
                }
            }

            Section("Supabase") {
                TextField("https://your-project.supabase.co", text: $urlString)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                SecureField("Anon (public) key", text: $anonKey)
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

            Section("Key") {
                if KeychainStore.hasKey {
                    Text("Using a key you entered on this device. Remove it to fall back to the one built into the app.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Remove saved key", role: .destructive) {
                        KeychainStore.deleteKey()
                        anonKey = ""
                        testResult = nil
                        urlString = app.client.baseURLString
                    }
                } else {
                    Text("Using the project built into the app — nothing to set up. Enter a URL and anon key above only if you want to point this device at a different Supabase project.")
                        .font(.footnote).foregroundStyle(.secondary)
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

            Section("Units") {
                Toggle("Use Fahrenheit", isOn: Binding(
                    get: { app.useFahrenheit },
                    set: { app.useFahrenheit = $0 }
                ))
            }
        }
        .navigationTitle("Settings")
        .onAppear {
            urlString = app.client.baseURLString
            threshold = app.dryThreshold
        }
        .sheet(isPresented: $showSignIn) {
            signInSheet
        }
    }

    private var signInSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Email", text: $signInEmail)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.emailAddress)
                    SecureField("Password", text: $signInPassword)
                }
                if let signInError {
                    Label(signInError, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
            .navigationTitle("Sign In")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showSignIn = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSigningIn ? "Signing in…" : "Sign In") {
                        Task { await signIn() }
                    }
                    .disabled(isSigningIn || signInEmail.isEmpty || signInPassword.isEmpty)
                }
            }
        }
    }

    private func signIn() async {
        isSigningIn = true
        defer { isSigningIn = false }
        do {
            try await app.auth.signIn(email: signInEmail, password: signInPassword)
            signInPassword = ""
            signInError = nil
            showSignIn = false
        } catch {
            signInError = error.localizedDescription
        }
    }

    private func saveAndTest() async {
        testing = true
        testResult = nil
        defer { testing = false }

        app.client.baseURLString = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if !anonKey.isEmpty {
            let status = KeychainStore.saveKey(anonKey.trimmingCharacters(in: .whitespacesAndNewlines))
            guard status == errSecSuccess else {
                testResult = .fail("Couldn't save the key to the Keychain (OSStatus \(status)).")
                return
            }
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
