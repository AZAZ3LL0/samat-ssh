import AgentKit
import Testing

@testable import ServerList

@MainActor struct SSHAgentUpdateTests {
    private func credentials(hostKey: SSHPublicKey = FakeSSHConnector.hostKey) -> SSHCredentials {
        SSHCredentials(host: "demo.local", port: 22, user: "pulse", key: .generate(), hostKey: hostKey)
    }

    @Test(arguments: ["0", "1000"])
    func updateUsesStoredIdentityAndOnlyRunsInstaller(uid: String) async throws {
        let server = FakeSSHConnector { command in
            SSHOutput(status: 0, stdout: command == "id -u" ? uid : "", stderr: "")
        }
        try await SSHAgentUpdate.run(credentials(), connector: server)
        let commands = await server.journal.commands
        #expect(commands.map(\.user) == ["pulse", "pulse"])
        #expect(commands.first?.command == "id -u")
        let installer = try #require(commands.last?.command)
        #expect(installer.contains("base64 -d"))
        #expect(installer.hasPrefix("sudo -n ") == (uid != "0"))
    }

    @Test func changedHostKeyRunsNothing() async {
        let server = DemoSSHServer.connector()
        await #expect(throws: SSHInstallError.ssh(.hostKeyMismatch(presented: FakeSSHConnector.hostKey))) {
            try await SSHAgentUpdate.run(credentials(hostKey: SSHKeyPair.generate().publicKey), connector: server)
        }
        #expect(await server.journal.commands.isEmpty)
    }

    @Test func failedInstallerDoesNotReportSuccess() async {
        let server = FakeSSHConnector { command in
            SSHOutput(status: command == "id -u" ? 0 : 1, stdout: "0", stderr: "")
        }
        await #expect(throws: SSHInstallError.self) {
            try await SSHAgentUpdate.run(credentials(), connector: server)
        }
    }
}
