import SwiftUI
import TawnyKit

/// Who is on, and turning on somebody else. Accounts are added on the iPhone, where the key can be pasted.
struct AccountsView: View {
    @ObservedObject private var session = Session.shared
    @State private var message: String?
    @State private var isAsking = false

    var body: some View {
        List {
            ForEach(session.names, id: \.self) { name in
                Button { session.turnOn(name) } label: {
                    HStack {
                        Text(name).lineLimit(1)
                        Spacer(minLength: 4)
                        if name == session.name { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                }
                .accessibilityAddTraits(name == session.name ? .isSelected : [])
                .accessibilityIdentifier("account.\(name)")
            }
            Section {
                Button("Update from iPhone", systemImage: "iphone") {
                    isAsking = true
                    message = nil
                    Task { message = await session.askPhone() ?? "Up to date."; isAsking = false }
                }
                .disabled(isAsking)
            } footer: { Text(message ?? "Add and remove accounts in Tawny on your iPhone.") }
        }
        .navigationTitle("Accounts")
    }
}
