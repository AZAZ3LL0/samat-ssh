import AgentKit
import DesignSystem
import SwiftUI

struct HostDetails: View {
    let metrics: HostMetrics

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.m) {
            row("Uptime", DSFormat.duration(seconds: metrics.uptimeSeconds.flatMap(Int.init(exactly:))))
                .accessibilityIdentifier("overview.uptime")
            let load = metrics.load.map {
                [$0.m1, $0.m5, $0.m15].map { $0.formatted(.number.precision(.fractionLength(2))) }
                    .joined(separator: " / ")
            }
            row("Load average (1 / 5 / 15 min)", load ?? DSFormat.placeholder)
                .accessibilityIdentifier("overview.load")
            row("Swap", capacity(used: metrics.swap?.usedBytes, total: metrics.swap?.totalBytes))
                .accessibilityIdentifier("overview.swap")
            Divider()
            Text("Disks", bundle: .module).font(.headline)
            if let disks = metrics.disks {
                if disks.isEmpty { Text("No local disks", bundle: .module) }
                ForEach(disks.indices, id: \.self) { index in
                    let disk = disks[index]
                    Text(verbatim: disk.mountPoint).font(.subheadline.bold())
                    row("Used", capacity(used: disk.usedBytes, total: disk.totalBytes))
                    row("Read", DSFormat.bps(disk.readBps))
                    row("Write", DSFormat.bps(disk.writeBps))
                }
            } else {
                Text(verbatim: DSFormat.placeholder)
            }
            Divider()
            Text("Network", bundle: .module).font(.headline)
            if let interfaces = metrics.network {
                if interfaces.isEmpty { Text("No interfaces", bundle: .module) }
                ForEach(interfaces, id: \.name) { interface in
                    Text(verbatim: interface.name).font(.subheadline.bold())
                    row("Received", DSFormat.bps(interface.rxBps))
                    row("Sent", DSFormat.bps(interface.txBps))
                }
            } else {
                Text(verbatim: DSFormat.placeholder)
            }
        }
    }

    private func row(_ label: LocalizedStringKey, _ value: String) -> some View {
        LabeledContent {
            Text(verbatim: value)
        } label: {
            Text(label, bundle: .module)
        }
    }

    private func capacity(used: Int64?, total: Int64?) -> String {
        guard used != nil || total != nil else { return DSFormat.placeholder }
        return String(localized: "\(DSFormat.bytes(used)) of \(DSFormat.bytes(total))", bundle: .module)
    }
}
