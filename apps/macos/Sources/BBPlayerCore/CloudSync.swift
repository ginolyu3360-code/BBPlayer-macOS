import Foundation

public struct CloudSyncProfile: Codable, Sendable {
    public let endpoint: URL
    public let serverID: String
    public let actor: String
    public let token: String

    public init(endpoint: String, serverID: String, actor: String, token: String) throws {
        guard let components = URLComponents(string: endpoint), components.scheme == "https",
              let host = components.host, !host.isEmpty, components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              components.path.isEmpty || components.path == "/",
              components.port.map({ (1...65535).contains($0) }) ?? true,
              let url = components.url,
              UUID(uuidString: serverID)?.uuidString == serverID,
              UUID(uuidString: actor)?.uuidString == actor, serverID != actor,
              (43...128).contains(token.utf8.count), token.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }) else {
            throw CloudSyncError.invalidProfile
        }
        self.endpoint = url; self.serverID = serverID; self.actor = actor; self.token = token
    }

    public func validated() throws -> Self {
        try Self(endpoint: endpoint.absoluteString, serverID: serverID, actor: actor, token: token)
    }
}

public enum CloudSyncError: LocalizedError {
    case invalidProfile, invalidResponse, responseTooLarge, rejected(Int), missingDependencies
    public var errorDescription: String? {
        switch self {
        case .invalidProfile: "云同步配置无效或资料库身份已更改。"
        case .invalidResponse: "云同步服务器身份或响应无效。"
        case .responseTooLarge: "同步数据超出单次传输上限。"
        case .rejected(409): "同步身份或前置记录冲突；本地资料保留，请检查迁移基线。"
        case .rejected(let code): "云同步请求被拒绝（\(code)）。"
        case .missingDependencies: "同步记录缺少前置操作；资料未被清空，请检查迁移基线。"
        }
    }
}

public struct CloudSyncRequest: Encodable, Sendable {
    public let version = 1
    public let serverID: String
    public let deviceID: String
    public let operations: [SyncOperation]
    public let acknowledged: [String]
    public let revision: [String: Int64]
    public let confirmed: [String]
    private enum CodingKeys: String, CodingKey { case version, serverID, deviceID, operations, acknowledged, revision, confirmed }
}
private final class CloudRedirectPolicy: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

/// No global TLS, cookie, cache or proxy settings are changed.
public enum CloudSyncTransport {
    public static func exchange(_ profile: CloudSyncProfile, _ request: CloudSyncRequest) async throws -> LANSyncResponse {
        let profile = try profile.validated()
        var urlRequest = URLRequest(url: profile.endpoint.appendingPathComponent("v1/cloud/sync"))
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("Bearer " + profile.token, forHTTPHeaderField: "Authorization")
        urlRequest.setValue(profile.actor, forHTTPHeaderField: "X-BBPlayer-Device")
        urlRequest.httpBody = try JSONEncoder().encode(request)
        let limit = 2 * 1024 * 1024
        guard (urlRequest.httpBody?.count ?? 0) <= limit else { throw CloudSyncError.responseTooLarge }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 120
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
        let session = URLSession(configuration: configuration, delegate: CloudRedirectPolicy(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: urlRequest)
        guard let http = response as? HTTPURLResponse else { throw CloudSyncError.invalidResponse }
        guard http.statusCode == 200 else { throw CloudSyncError.rejected(http.statusCode) }
        guard response.expectedContentLength <= Int64(limit) else { throw CloudSyncError.responseTooLarge }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw CloudSyncError.responseTooLarge }
            data.append(byte)
        }
        return try JSONDecoder().decode(LANSyncResponse.self, from: data)
    }
}

/// One bounded exchange, using the existing durable causal outbox instead of a second library.
@MainActor public final class CloudSyncSession {
    public let profile: CloudSyncProfile
    private let engine: SyncEngine
    private var pending: [String] = []
    private var running = false
    public private(set) var didReceive = false
    public init(profile: CloudSyncProfile, engine: SyncEngine) throws {
        self.profile = try profile.validated()
        guard profile.actor == engine.actor else { throw CloudSyncError.invalidProfile }
        self.engine = engine
    }

    public func revisionSnapshot() throws -> [String: Int64] { try engine.revision() }

    public func step(transport: (CloudSyncProfile, CloudSyncRequest) async throws -> LANSyncResponse = CloudSyncTransport.exchange) async throws -> Bool {
        guard !running else { return true }
        running = true; defer { running = false }
        try Task.checkCancellation()
        didReceive = false
        let peer = "cloud:" + profile.serverID
        let snapshot = try engine.cloudSnapshot(peer: peer)
        guard snapshot.revision.count <= 64, snapshot.confirmed.count <= 64 else { throw CloudSyncError.invalidResponse }
        let candidates = snapshot.operations
        var outgoing: [SyncOperation] = [], size = 0
        for op in candidates {
            let count = try JSONEncoder().encode(op).count
            guard count <= 1_048_576 else { throw CloudSyncError.responseTooLarge }
            if !outgoing.isEmpty && size + count > 128 * 1024 { break }
            outgoing.append(op); size += count
        }
        let response = try await transport(profile, CloudSyncRequest(serverID: profile.serverID, deviceID: profile.actor, operations: outgoing, acknowledged: pending, revision: snapshot.revision, confirmed: snapshot.confirmed))
        try Task.checkCancellation()
        guard response.version == 1, response.deviceID == profile.serverID, response.actor == profile.serverID,
              response.operations.count <= 200, response.acknowledged.count <= 200,
              Set(response.acknowledged) == Set(outgoing.map(\.id)),
              Set(response.acknowledged).count == response.acknowledged.count else { throw CloudSyncError.invalidResponse }
        let acknowledged = try engine.receiveCloudPage(response.operations, peer: peer, uploaded: response.acknowledged)
        pending = acknowledged
        didReceive = !acknowledged.isEmpty
        let hasOutgoing = try !engine.outbox(peer: "cloud:" + profile.serverID, limit: 1).isEmpty
        return response.remaining || !pending.isEmpty || hasOutgoing
    }
}
