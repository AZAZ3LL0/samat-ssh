import AgentKit
import DesignSystem
import SwiftUI

/// Stands in for a feature tab until its slice lands.
struct UpcomingTab: View {
    let systemImage: String

    var body: some View {
        EmptyState(
            title: String(localized: "Coming soon"),
            message: String(localized: "This tab arrives in a later update."),
            systemImage: systemImage
        )
    }
}

/// What the agent reported about itself; replaced by the system info screen in S5.1.
struct AgentInfoTab: View {
    let context: ServerContext

    var body: some View {
        if let info = context.info {
            List {
                LabeledContent("Hostname", value: info.hostname)
                LabeledContent("Agent version", value: info.agentVersion)
                LabeledContent("API version", value: String(info.apiVersion))
                Section("Features") {
                    ForEach(info.features, id: \.self) { feature in
                        Text(verbatim: feature.rawValue)
                            .font(DS.Typography.log)
                    }
                }
                if info.apiVersion >= 3 {
                    NavigationLink("Devices") {
                        DeviceList(client: context.client)
                            .id(context.serverId)
                    }
                }
            }
        } else {
            ProgressView()
        }
    }
}

private struct DeviceList: View {
    let client: any AgentClient
    @State private var devices: [DeviceToken]?
    @State private var error: AgentError?
    @State private var selection: DeviceToken?
    @State private var retryKeys: [String: UUID] = [:]

    var body: some View {
        List {
            if let error {
                ErrorBanner(error: error) { Task { await load() } }
            }
            if let devices {
                ForEach(devices, id: \.id) { device in
                    if device.current {
                        LabeledContent(device.deviceName) { Text("This device") }
                            .accessibilityIdentifier("device.current")
                    } else {
                        Button {
                            selection = device
                        } label: {
                            LabeledContent(device.deviceName) { Text("Revoke access") }
                        }
                        .accessibilityIdentifier("device.revoke.\(device.id)")
                    }
                }
            } else if error == nil {
                ProgressView()
            }
        }
        .navigationTitle("Devices")
        .task { await load() }
        .sheet(isPresented: Binding(get: { selection != nil }, set: { if !$0 { selection = nil } })) {
            if let device = selection {
                ConfirmActionSheet(
                    title: String(localized: "Revoke access"),
                    message: String(localized: "Disconnect \(device.deviceName) from this server?"),
                    destructive: true, requiresBiometrics: true
                ) {
                    let key = retryKeys[device.id] ?? UUID()
                    retryKeys[device.id] = key
                    do throws(AgentError) {
                        try await client.revokeDevice(id: device.id, idempotencyKey: key)
                        devices?.removeAll { $0.id == device.id }
                        retryKeys[device.id] = nil
                        error = nil
                    } catch let failure { error = failure }
                }
            }
        }
    }

    private func load() async {
        do {
            devices = try await client.devices()
            error = nil
        } catch { self.error = error }
    }
}
