import AgentKit
import Foundation
import Persistence
import SwiftData

/// Updates an already paired server using its saved SSH identity and confirmed host key.
@MainActor public enum SSHAgentUpdate {
    public static func perform(
        serverId: UUID, connector: any SSHConnector, secrets: any SecretStore, context: ModelContext
    ) async throws {
        let query = FetchDescriptor<ServerRecord>(predicate: #Predicate { $0.id == serverId })
        guard let record = try context.fetch(query).first,
            let host = record.sshHost, let port = record.sshPort, let user = record.sshUser,
            let seed = try secrets.read(.sshKey(serverId)), let pin = try secrets.read(.sshHostKey(serverId)),
            let line = String(data: pin, encoding: .utf8), let hostKey = SSHPublicKey(openSSH: line)
        else { throw MissingSSHIdentity() }
        let credentials = SSHCredentials(
            host: host, port: port, user: user, key: try SSHKeyPair(rawRepresentation: seed), hostKey: hostKey)
        try await run(credentials, connector: connector)
    }

    public struct MissingSSHIdentity: Error {}

    static func run(_ credentials: SSHCredentials, connector: any SSHConnector) async throws {
        guard let script = SSHInstallModel.bundledScript else {
            throw SSHInstallError.commandFailed("install.sh is missing")
        }
        do {
            let session = try await connector.connect(
                host: credentials.host, port: credentials.port, user: credentials.user,
                auth: .key(credentials.key), trusting: credentials.hostKey)
            do {
                let identity = try await session.run("id -u")
                guard identity.status == 0,
                    let uid = UInt32(identity.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
                else { throw SSHInstallError.commandFailed("id -u") }
                let command = SSHInstallModel.scriptCommand(script)
                let output = try await session.run(uid == 0 ? command : "sudo -n " + command)
                guard output.status == 0 else {
                    throw SSHInstallError.commandFailed("install.sh (exit \(output.status))")
                }
            } catch {
                await session.close()
                throw error
            }
            await session.close()
        } catch let error as SSHError {
            throw SSHInstallError.ssh(error)
        }
    }
}
