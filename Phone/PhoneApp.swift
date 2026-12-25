import LocalAuthentication
import SwiftUI
import TawnyKit

@main
struct PhoneApp: App {
    init() { Link.shared.start() }

    var body: some Scene { WindowGroup { Gate { LoginView() } } }
}

/// Face ID before anything is shown, and a cover while the app is not in front.
struct Gate<Content: View>: View {
    @Environment(\.scenePhase) private var phase
    @State private var isOpen = false
    @State private var asking = false
    @ViewBuilder let content: Content

    var body: some View {
        ZStack {
            if isOpen { content }
            if !isOpen || phase != .active {
                Color(.systemBackground).ignoresSafeArea()
                VStack(spacing: 20) {
                    Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(.secondary)
                    if !isOpen, phase == .active { Button("Unlock") { unlock() }.buttonStyle(.borderedProminent) }
                }
            }
        }
        // Face ID itself makes the app inactive for a moment, so only the background locks.
        .onChange(of: phase, initial: true) { _, now in
            if now == .background { isOpen = false }
            if now == .active, !isOpen { unlock() }
        }
    }

    private func unlock() {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "TawnyDemo") { isOpen = true; return }
        #endif
        guard !asking else { return }
        let context = LAContext()
        // Without a passcode on the iPhone there is nothing to ask for.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { isOpen = true; return }
        asking = true
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Open Tawny") { ok, _ in
            Task { @MainActor in
                asking = false
                if ok { isOpen = true }
            }
        }
    }
}

struct LoginView: View {
    @State private var saved = Vault.read()
    @State private var name = ""
    @State private var key = ""
    @State private var message: String?
    @State private var checking = false
    @State private var asksToSignOut = false

    var body: some View {
        NavigationStack {
            Form {
                if let saved { signedIn(saved) } else { form }
            }
            .navigationTitle("Tawny")
        }
    }

    @ViewBuilder private func signedIn(_ login: Login) -> some View {
        Section {
            LabeledContent("Signed in as", value: login.name)
        } footer: {
            Text(Link.shared.watchHasApp ? "Open Tawny on the Watch: it takes the login from here." : "Tawny is not on the Watch yet.")
        }
        Section {
            Button("Sign Out", role: .destructive) { asksToSignOut = true }
                .confirmationDialog("Sign out on the iPhone and the Watch?", isPresented: $asksToSignOut, titleVisibility: .visible) {
                    Button("Sign Out", role: .destructive) {
                        Vault.write(nil)
                        saved = nil
                        Link.shared.tellWatch(signedIn: false)
                    }
                }
        }
    }

    @ViewBuilder private var form: some View {
        Section {
            TextField("User name", text: $name).textContentType(.username)
            SecureField("API key", text: $key)
        } footer: {
            Text("The API key is not your password. On the site: My profile, Manage API Keys. It is kept in this iPhone's Keychain and on your Watch.")
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        Section {
            Button(checking ? "Checking" : "Sign In") { signIn() }
                .disabled(checking || name.isEmpty || key.isEmpty)
            SwiftUI.Link("Open the API keys page", destination: URL(string: "https://e621.net/api_keys")!)
        } footer: {
            if let message { Text(message).foregroundStyle(.red) }
        }
    }

    private func signIn() {
        let login = Login(name: name, key: key)
        checking = true
        message = nil
        Task {
            defer { checking = false }
            do {
                let account = try await Site(login: login).account()
                // With a wrong key the site may answer as for a visitor.
                guard account.id != nil else { throw SiteError.login }
                guard Vault.write(login) else { message = "The Keychain refused to save the login."; return }
                saved = login
                key = ""
                Link.shared.tellWatch(signedIn: true)
            } catch SiteError.login {
                message = "The site does not accept this name and key."
            } catch SiteError.refused(let reason) {
                message = reason ?? "The site refused."
            } catch {
                message = "The site could not be reached. Try again."
            }
        }
    }
}
