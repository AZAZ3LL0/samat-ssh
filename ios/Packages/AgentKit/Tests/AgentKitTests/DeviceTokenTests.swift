import Foundation
import Testing

@testable import AgentKit

struct DeviceTokenTests {
    @Test func revokingAnotherDeviceIsIdempotentAndServerScoped() async throws {
        let client = FakeAgentClient()
        let devices = try await client.devices()
        let other = try #require(devices.first { !$0.current })
        let key = UUID()
        try await client.revokeDevice(id: other.id, idempotencyKey: key)
        try await client.revokeDevice(id: other.id, idempotencyKey: key)
        #expect(try await client.devices() == devices.filter(\.current))
        #expect(try await FakeAgentClient().devices().count == 2)
    }

    @Test func rejectsCurrentDevice() async throws {
        let client = FakeAgentClient()
        let current = try #require(try await client.devices().first { $0.current })
        await #expect(throws: AgentError.server(.forbidden, requestId: "demo")) {
            try await client.revokeDevice(id: current.id, idempotencyKey: UUID())
        }
    }
}
