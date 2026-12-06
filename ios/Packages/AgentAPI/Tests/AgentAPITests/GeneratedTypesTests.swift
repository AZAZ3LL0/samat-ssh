import Foundation
import Testing

@testable import AgentAPI

@Suite struct GeneratedTypesTests {
    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    @Test func decodesAgentInfo() throws {
        let json = Data(
            """
            {"agentVersion":"0.1.0","apiVersion":1,"minClientApiVersion":1,
             "hostname":"demo","features":["host_metrics","history"]}
            """.utf8
        )
        let info = try decoder.decode(Components.Schemas.AgentInfo.self, from: json)
        #expect(info.apiVersion == 1)
        #expect(info.features == [.hostMetrics, .history])
    }

    @Test(arguments: ["", #","swap":null,"load":null,"disks":null,"network":null,"uptimeSeconds":null"#])
    func decodesLegacyAndUnavailableHostMetrics(extra: String) throws {
        let json = """
            {"ts":"2026-11-15T10:00:00Z","cpu":{"usageRatio":0.1,"cores":2},
             "memory":{"totalBytes":10,"usedBytes":4,"availableBytes":6}\(extra)}
            """
        let host = try decoder.decode(Components.Schemas.HostMetrics.self, from: Data(json.utf8))
        #expect(host.cpu.cores == 2)
        #expect(host.swap == nil && host.load == nil && host.disks == nil && host.network == nil)
        #expect(host.uptimeSeconds == nil)
    }

    @Test func decodesErrorWithKnownCode() throws {
        let json = Data(#"{"code":"rate_limited","message":"slow down","requestId":"r-1"}"#.utf8)
        let error = try decoder.decode(Components.Schemas._Error.self, from: json)
        #expect(error.code == .rateLimited)
        #expect(error.requestId == "r-1")
    }

    @Test func rejectsUnknownErrorCode() {
        let json = Data(#"{"code":"made_up","message":"","requestId":"r-1"}"#.utf8)
        #expect(throws: (any Swift.Error).self) {
            try decoder.decode(Components.Schemas._Error.self, from: json)
        }
    }
}
