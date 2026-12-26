import Foundation

/// Never use a URL from GitHub metadata as an authenticated request target.
enum UpdateEndpoint: Equatable, Sendable {
    case latest
    case asset(id: Int64, size: Int)

    static let apiVersion = "2026-03-10"
    var path: String {
        let releases = "/repos/yama36/benihime/releases"
        switch self {
        case .latest: return releases + "/latest"
        case .asset(let id, _): return releases + "/assets/\(id)"
        }
    }

    var accept: String {
        switch self {
        case .latest: return "application/vnd.github+json"
        case .asset: return "application/octet-stream"
        }
    }

    var limit: Int {
        switch self {
        case .latest: return 1024 * 1024
        case .asset(_, let size): return min(size, VerifiedUpdate.maxBytes)
        }
    }
}

protocol UpdateTransport: Sendable {
    func fetch(_ endpoint: UpdateEndpoint) async throws -> Data
}

private struct GitHubRelease: Decodable {
    let tag_name: String
    let draft: Bool
    let prerelease: Bool
    let assets: [Asset]

    struct Asset: Decodable {
        let id: Int64
        let name: String
        let size: Int
        let state: String
    }
}

public enum UpdatePhase: String, Equatable, Sendable {
    case checking = "最新版を確認中…"
    case downloading = "更新をダウンロード中…"
    case verifying = "更新の署名を確認中…"
}

public enum UpdateResult: Sendable {
    case current(ReleaseVersion)
    case downloaded(VerifiedUpdate)
}

public enum UpdateSource {
    public static let filename = "benihime.benihimeupdate"

    public static func check(
        installed: ReleaseVersion?, token: UpdateToken?, bundle: Bundle = .main,
        progress: @Sendable (UpdatePhase) async -> Void = { _ in }
    ) async throws -> UpdateResult {
        let connection: any UpdateTransport
        if let token { connection = GitHubHTTPS(token: token) }
        else { connection = UpdateCLI() }
        return try await check(installed: installed, key: VerifiedUpdate.publicKey(in: bundle),
                               connection: connection, progress: progress)
    }

    /// A nil installed version is an explicit full verification (first
    /// connection or read-only diagnostic). Normal checks skip old assets.
    static func check(
        installed: ReleaseVersion?, key: Data, connection: any UpdateTransport,
        progress: @Sendable (UpdatePhase) async -> Void = { _ in }
    ) async throws -> UpdateResult {
        try Task.checkCancellation()
        await progress(.checking)
        try Task.checkCancellation()
        let info = try await connection.fetch(.latest)
        try Task.checkCancellation()
        let prefix = "benihime-v"
        guard info.count <= UpdateEndpoint.latest.limit,
              let release = try? JSONDecoder().decode(GitHubRelease.self, from: info),
              !release.draft, !release.prerelease, release.tag_name.hasPrefix(prefix),
              let version = ReleaseVersion(String(release.tag_name.dropFirst(prefix.count)))
        else { throw UpdateError.release }
        let assets = release.assets.filter { $0.name == filename }
        guard assets.count == 1, let asset = assets.first, asset.id > 0,
              asset.state == "uploaded", (65...VerifiedUpdate.maxBytes).contains(asset.size)
        else { throw UpdateError.release }
        if let installed, version <= installed { return .current(version) }

        await progress(.downloading)
        try Task.checkCancellation()
        let data = try await connection.fetch(.asset(id: asset.id, size: asset.size))
        try Task.checkCancellation()
        guard data.count == asset.size else { throw UpdateError.release }
        await progress(.verifying)
        try Task.checkCancellation()
        let update = try VerifiedUpdate(data: data, key: key)
        guard update.version == version else { throw UpdateError.release }
        try Task.checkCancellation()
        return .downloaded(update)
    }
}

/// GitHub may serve the bytes directly or redirect to a temporary URL.
/// A fresh GET drops authorization, cookies and all API-specific headers.
final class UpdateRedirectPolicy: NSObject, URLSessionTaskDelegate {
    private let endpoint: UpdateEndpoint
    init(_ endpoint: UpdateEndpoint) { self.endpoint = endpoint }

    func downloadRequest(to url: URL) -> URLRequest? {
        guard case .asset = endpoint, url.scheme == "https", url.port == nil || url.port == 443,
              url.user == nil, url.password == nil, url.fragment == nil,
              let host = url.host?.lowercased(),
              ["release-assets.githubusercontent.com", "objects.githubusercontent.com",
               "github-releases.githubusercontent.com"].contains(host) else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpShouldHandleCookies = false
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        return request
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(request.url.flatMap { downloadRequest(to: $0) })
    }
}

struct GitHubHTTPS: UpdateTransport {
    let token: UpdateToken

    func request(_ endpoint: UpdateEndpoint) -> URLRequest {
        let url = URL(string: "https://api.github.com" + endpoint.path)!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("benihime-macOS", forHTTPHeaderField: "User-Agent")
        request.setValue(endpoint.accept, forHTTPHeaderField: "Accept")
        request.setValue(UpdateEndpoint.apiVersion, forHTTPHeaderField: "X-GitHub-Api-Version")
        request.httpShouldHandleCookies = false
        token.authorize(&request)
        return request
    }

    static func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 45
        return config
    }

    func fetch(_ endpoint: UpdateEndpoint) async throws -> Data {
        try await fetch(endpoint, configuration: Self.configuration())
    }

    func fetch(_ endpoint: UpdateEndpoint, configuration: URLSessionConfiguration) async throws -> Data {
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        do {
            let (bytes, response) = try await session.bytes(for: request(endpoint),
                                                           delegate: UpdateRedirectPolicy(endpoint))
            guard let http = response as? HTTPURLResponse else { throw UpdateError.network }
            switch http.statusCode {
            case 200: break
            case 429: throw UpdateError.limit
            case 403 where http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0":
                throw UpdateError.limit
            case 401, 403, 404: throw UpdateError.credentials
            case 300..<400: throw UpdateError.release
            default: throw UpdateError.network
            }
            guard http.expectedContentLength <= Int64(endpoint.limit) else { throw UpdateError.file }
            var data = Data()
            data.reserveCapacity(min(endpoint.limit, max(0, Int(http.expectedContentLength))))
            for try await byte in bytes {
                if data.count % 65536 == 0 { try Task.checkCancellation() }
                guard data.count < endpoint.limit else { throw UpdateError.file }
                data.append(byte)
            }
            return data
        } catch let error as UpdateError {
            throw error
        } catch {
            // Foundation errors can contain signed asset URLs. Keep all
            // request details and server responses out of alerts and logs.
            try Task.checkCancellation()
            throw UpdateError.network
        }
    }
}
