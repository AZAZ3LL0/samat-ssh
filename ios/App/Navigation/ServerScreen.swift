import AgentKit
import DesignSystem
import ServerList
import SwiftUI

/// A server with its tabs from `ServerTabRegistry`, shown once the agent has answered `info`.
struct ServerScreen: View {
    let entry: ServerEntry
    /// Every server of the list, for the switcher in the header.
    let entries: [ServerEntry]
    let onSelect: (ServerEntry.ID) -> Void
    @Environment(AppEnvironment.self) private var environment
    /// Built once per server in `task`, not in `body`: a live client owns a URLSession.
    @State private var context: ServerContext?

    @State private var confirmUpdate = false
    @State private var updateFailure: String?

    var body: some View {
        Group {
            if let context {
                content(context)
                    .environment(context)
            } else {
                ProgressView()
            }
        }
        .navigationTitle(entry.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { switcher }
            if let context {
                ToolbarItem(placement: .topBarTrailing) {
                    ConnectionIndicator(state: context.connection)
                }
            }
        }
        .sheet(isPresented: $confirmUpdate) {
            if let context {
                ConfirmActionSheet(
                    title: String(localized: "Update over SSH"),
                    message: String(localized: "The agent on \(entry.name) will restart."),
                    destructive: true, requiresBiometrics: true
                ) {
                    do {
                        try await SSHAgentUpdate.perform(
                            serverId: context.serverId, connector: environment.sshConnector,
                            secrets: environment.secrets, context: environment.container.mainContext)
                        await context.connect()
                    } catch is SSHAgentUpdate.MissingSSHIdentity {
                        updateFailure = String(localized: "No saved SSH identity. Update the agent on the server.")
                    } catch let error as SSHInstallError {
                        updateFailure = SSHInstallView.message(error)
                    } catch {
                        updateFailure = String(localized: "Could not read the saved SSH settings.")
                    }
                }
            }
        }
        .task(id: entry.id) {
            updateFailure = nil
            let context = environment.makeContext(for: entry)
            self.context = context
            await context.connect()
        }
    }

    /// Quick switch between servers without going back to the list.
    private var switcher: some View {
        Menu {
            ForEach(entries) { other in
                Button {
                    onSelect(other.id)
                } label: {
                    if other.id == entry.id {
                        Label(other.name, systemImage: "checkmark")
                    } else {
                        Text(other.name)
                    }
                }
            }
        } label: {
            HStack(spacing: DS.Spacing.xs) {
                Text(entry.name).font(.headline)
                Image(systemName: "chevron.down").imageScale(.small)
            }
            .foregroundStyle(.primary)
        }
        .disabled(entries.count < 2)
        .accessibilityIdentifier("server.switcher")
    }

    @ViewBuilder private func content(_ context: ServerContext) -> some View {
        if let error = context.error {
            switch error {
            case .incompatibleAgent:
                versionScreen("Update the agent", icon: "server.rack", error: error, context: context)
            case .incompatibleClient:
                versionScreen("Update the app", icon: "iphone", error: error, context: context)
            default:
                VStack {
                    ErrorBanner(error: error) { Task { await context.connect() } }
                        .padding(DS.Spacing.l)
                    Spacer()
                }
            }
        } else if let info = context.info {
            TabView {
                ForEach(ServerTabRegistry.visible(for: info)) { tab in
                    tab.makeView(context)
                        .tabItem { Label(String(localized: tab.title), systemImage: tab.systemImage) }
                        .tag(tab.id)
                }
            }
        } else {
            ProgressView()
        }
    }

    private func versionScreen(
        _ title: LocalizedStringKey, icon: String, error: AgentError, context: ServerContext
    ) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: icon)
        } description: {
            Text(ErrorBanner.message(for: error))
        } actions: {
            if case .incompatibleAgent = error {
                Button("Update over SSH") {
                    updateFailure = nil
                    confirmUpdate = true
                }
                if let updateFailure { Text(updateFailure) }
            }
            Button("Check again") { Task { await context.connect() } }
        }
        .accessibilityIdentifier("server.version")
    }
}
