import AgentAPI
import Foundation
import HTTPTypes
import OpenAPIRuntime
import OpenAPIURLSession

/// `AgentClient` over HTTPS and WebSocket with the agent's SPKI pinned.
public final class LiveAgentClient: AgentClient {
    private let session: URLSession
    private let delegate: PinningDelegate
    private let client: Client
    private let transport: WebSocketTransport

    /// - Parameters:
    ///   - baseURL: `https://<host>:<port>`, without the `/v1` prefix.
    ///   - pin: the SPKI fingerprint from pairing.
    ///   - token: the device token; `nil` before pairing, when only public endpoints answer.
    public convenience init(baseURL: URL, pin: String, token: String?) {
        self.init(baseURL: baseURL, trustedPin: pin, token: token)
    }

    /// - Parameter trustedPin: `nil` trusts any agent key and records it; only `probe` passes `nil`.
    private init(baseURL: URL, trustedPin: String?, token: String?) {
        let delegate = PinningDelegate(pin: trustedPin)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        self.session = session
        self.delegate = delegate
        self.client = Client(
            serverURL: baseURL,
            configuration: Configuration(dateTranscoder: .iso8601WithFractionalSeconds),
            transport: URLSessionTransport(configuration: .init(session: session)),
            middlewares: token.map { [BearerAuth(token: $0)] } ?? []
        )
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        components?.scheme = "wss"
        components?.path = "/v1/ws"
        let socketURL = components?.url ?? baseURL.appending(path: "v1/ws")
        self.transport = WebSocketTransport(
            connector: URLSessionWebSocketConnector(session: session, url: socketURL, token: token, delegate: delegate)
        )
    }

    deinit {
        // The session retains its delegate until invalidated.
        session.finishTasksAndInvalidate()
    }

    public func info() async throws(AgentError) -> AgentInfo {
        switch try await call({ try await self.client.getInfo() }) {
        case .ok(let response):
            return try decodeBody { try response.body.json }
        case .default(let status, let response):
            throw AgentError(status: status, body: try? response.body.json)
        }
    }

    public func hostMetrics() async throws(AgentError) -> HostMetrics {
        switch try await call({ try await self.client.getMetricsHost() }) {
        case .ok(let response):
            return try decodeBody { try response.body.json }
        case .default(let status, let response):
            throw AgentError(status: status, body: try? response.body.json)
        }
    }

    public func pair(code: String, deviceName: String) async throws(AgentError) -> PairResponse {
        let body = Components.Schemas.PairRequest(code: code, deviceName: deviceName)
        switch try await call({ try await self.client.pair(body: .json(body)) }) {
        case .ok(let response):
            return try decodeBody { try response.body.json }
        case .default(let status, let response):
            throw AgentError(status: status, body: try? response.body.json)
        }
    }

    public func devices() async throws(AgentError) -> [DeviceToken] {
        var devices: [DeviceToken] = []
        var cursor: String?
        var visited = Set<String>()
        repeat {
            let query = Operations.ListTokens.Input.Query(cursor: cursor)
            switch try await call({ try await self.client.listTokens(query: query) }) {
            case .ok(let response):
                let page = try decodeBody { try response.body.json }
                devices.append(contentsOf: page.items)
                cursor = page.nextCursor
                if let cursor, !visited.insert(cursor).inserted { throw .decoding }
            case .default(let status, let response):
                throw AgentError(status: status, body: try? response.body.json)
            }
        } while cursor != nil
        return devices
    }

    public func revokeDevice(id: String, idempotencyKey: UUID) async throws(AgentError) {
        guard id != "self" else { throw .decoding }
        let headers = Operations.RevokeToken.Input.Headers(idempotencyKey: idempotencyKey.uuidString.lowercased())
        switch try await call({ try await self.client.revokeToken(path: .init(id: id), headers: headers) }) {
        case .noContent: return
        case .default(let status, let response):
            throw AgentError(status: status, body: try? response.body.json)
        }
    }

    public func revokeOwnToken(idempotencyKey: UUID) async throws(AgentError) {
        let headers = Operations.RevokeOwnToken.Input.Headers(idempotencyKey: idempotencyKey.uuidString.lowercased())
        try Self.revokeOutcome(try await call({ try await self.client.revokeOwnToken(headers: headers) }))
    }

    /// The contract answers a retry after success with 401: the token this request carries is the revoked one.
    static func revokeOutcome(_ output: Operations.RevokeOwnToken.Output) throws(AgentError) {
        switch output {
        case .noContent:
            return
        case .default(let status, _) where status == 401:
            return
        case .default(let status, let response):
            throw AgentError(status: status, body: try? response.body.json)
        }
    }

    /// Reads `GET /v1/info` from an agent whose key is not known yet and returns the key it
    /// presented. Nothing else trusts that key until the user confirms it matches `pulse-agent pair`.
    public static func probe(baseURL: URL) async throws(AgentError) -> AgentProbe {
        let client = LiveAgentClient(baseURL: baseURL, trustedPin: nil, token: nil)
        let info = try await client.info()
        guard let fingerprint = client.delegate.presentedFingerprint else { throw .pinMismatch }
        return AgentProbe(info: info, fingerprint: fingerprint)
    }

    public func subscribe<T: Decodable & Sendable>(
        _ topic: WsTopic<T>
    ) -> AsyncThrowingStream<WsEvent<T>, any Error> {
        transport.subscribe(topic)
    }

    private func call<T>(_ operation: () async throws -> T) async throws(AgentError) -> T {
        do {
            return try await operation()
        } catch {
            throw AgentError(error, pinRejected: delegate.didRejectPin)
        }
    }

    private func decodeBody<T>(_ body: () throws -> T) throws(AgentError) -> T {
        do {
            return try body()
        } catch {
            throw .decoding
        }
    }
}

/// Adds the device token. The token never reaches a log: this is the only place that reads it.
private struct BearerAuth: ClientMiddleware {
    let token: String

    func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String,
        next: @Sendable (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        var request = request
        request.headerFields[.authorization] = "Bearer \(token)"
        return try await next(request, body, baseURL)
    }
}
