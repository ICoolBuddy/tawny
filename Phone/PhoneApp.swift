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

/// What is being typed. It outlives the lock: the API key is copied from Safari, and coming back must not empty the form. Only in memory.
@MainActor
private final class Draft: ObservableObject {
    static let shared = Draft()
    @Published var name = ""
    @Published var key = ""
    @Published var isAdding = false

    func clear() { name = ""; key = ""; isAdding = false }
}

struct LoginView: View {
    @State private var book = Self.read()
    @ObservedObject private var draft = Draft.shared
    @State private var message: String?
    @State private var checking = false
    @State private var leaving: Login?

    private static func read() -> AccountBook { if case .book(let book) = Vault.read() { book } else { AccountBook() } }

    var body: some View {
        NavigationStack {
            Form {
                if !book.isEmpty { accounts }
                if book.isEmpty || draft.isAdding { form }
            }
            .navigationTitle("Tawny")
        }
    }

    @ViewBuilder private var accounts: some View {
        Section {
            ForEach(book.logins, id: \.id) { login in
                HStack {
                    Label(login.name, systemImage: "person.crop.circle.fill")
                    Spacer()
                    Button("Sign Out", role: .destructive) { leaving = login }.buttonStyle(.borderless)
                }
            }
            if !draft.isAdding { Button("Add an Account", systemImage: "plus") { draft.isAdding = true } }
        } header: { Text("Accounts") } footer: {
            Text(Link.shared.watchHasApp ? "The Watch takes the accounts from here. Which one is on is chosen there." : "Tawny is not on the Watch yet.")
        }
        .confirmationDialog("Sign out \(leaving?.name ?? "") on the iPhone and the Watch?", isPresented: Binding { leaving != nil } set: { if !$0 { leaving = nil } }, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { if let leaving { signOut(leaving) } }
        }
    }

    private func signOut(_ login: Login) {
        var new = book
        new.remove(login.id)
        guard Vault.write(new) else { message = "The Keychain refused."; return }
        book = new
        Link.shared.tellWatch(signedIn: !new.isEmpty)
    }

    @ViewBuilder private var form: some View {
        Section {
            TextField("User name", text: $draft.name).textContentType(.username)
            SecureField("API key", text: $draft.key)
        } header: { if !book.isEmpty { Text("Another account") } } footer: {
            Text("The API key is not your password. On the site: My profile, Manage API Keys. It is kept in this iPhone's Keychain and on your Watch.")
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        Section {
            Button(checking ? "Checking" : "Sign In") { signIn() }
                .disabled(checking || draft.name.isEmpty || draft.key.isEmpty)
            if draft.isAdding { Button("Cancel", role: .cancel) { draft.clear(); message = nil } }
            SwiftUI.Link("Open the API keys page", destination: URL(string: "https://e621.net/api_keys")!)
        } footer: {
            if let message { Text(message).foregroundStyle(.red) }
        }
    }

    private func signIn() {
        let login = Login(name: draft.name, key: draft.key)
        checking = true
        message = nil
        Task {
            defer { checking = false }
            do {
                let account = try await Site(login: login).account()
                // With a wrong key the site may answer as for a visitor.
                guard account.id != nil else { throw SiteError.login }
                var new = Self.read()
                // As the site writes it.
                new.add(Login(name: account.name ?? login.name, key: login.key))
                guard Vault.write(new) else { message = "The Keychain refused to save the login."; return }
                book = new
                draft.clear()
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
