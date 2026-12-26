import Foundation
import Testing
@testable import BenihimeCore

/// No network access. Each request is routed by its synthetic numeric ID.
private final class ReleaseResponses: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, url.host == "api.github.com",
              request.value(forHTTPHeaderField: "Authorization") == nil,
              request.value(forHTTPHeaderField: "Cookie") == nil else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let id = Int(url.lastPathComponent) ?? 0
        if id == 1 {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let body = Data("test response".utf8)
        let code = id == 2 ? 403 : (id < 100 ? 200 : id)
        let headers = id == 2 ? ["X-RateLimit-Remaining": "0"] :
            (id == 3 ? ["Content-Length": "99999999"] : [:])
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

struct UpdateHTTPTests {
    private func configuration() -> URLSessionConfiguration {
        let config = GitHubHTTPS.configuration()
        config.protocolClasses = [ReleaseResponses.self]
        return config
    }

    @Test func metadataAndAssetUseOnlyThePublicRepositoryWithoutCredentials() {
        let transport = GitHubHTTPS()
        let meta = transport.request(.latest)
        let asset = transport.request(.asset(id: 300, size: 4096))
        #expect(meta.url?.absoluteString == "https://api.github.com/repos/yama36/benihime/releases/latest")
        #expect(asset.url?.absoluteString == "https://api.github.com/repos/yama36/benihime/releases/assets/300")
        #expect(meta.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
        #expect(asset.value(forHTTPHeaderField: "Accept") == "application/octet-stream")
        for request in [meta, asset] {
            #expect(request.httpMethod == "GET" && request.httpBody == nil)
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
            #expect(request.url?.user == nil && request.url?.password == nil && request.url?.query == nil)
            #expect(!request.httpShouldHandleCookies)
        }
        let config = GitHubHTTPS.configuration()
        #expect(!config.httpShouldSetCookies && config.httpCookieStorage == nil)
        #expect(config.urlCache == nil && config.urlCredentialStorage == nil)
        #expect(config.timeoutIntervalForResource < 60)
    }

    @Test func releaseRedirectDropsSecretsAndRejectsOtherSites() throws {
        let allowed = try #require(URL(string: "https://release-assets.githubusercontent.com/asset?signed=sample"))
        let policy = UpdateRedirectPolicy(.asset(id: 20, size: 100))
        let request = try #require(policy.downloadRequest(to: allowed))
        #expect(request.url == allowed && !request.httpShouldHandleCookies)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(request.value(forHTTPHeaderField: "X-GitHub-Api-Version") == nil)
        #expect(UpdateRedirectPolicy(.latest).downloadRequest(to: allowed) == nil)
        for link in ["http://release-assets.githubusercontent.com/a",
                     "https://release-assets.githubusercontent.com.example.invalid/a",
                     "https://github.com/a", "file:///tmp/test",
                     "https://guest@objects.githubusercontent.com/a",
                     "https://objects.githubusercontent.com:9090/a"] {
            let url = try #require(URL(string: link))
            #expect(policy.downloadRequest(to: url) == nil)
        }
    }

    @Test func handlesDownloadWithOrWithoutDeclaredLength() async throws {
        let client = GitHubHTTPS()
        let metadata = try await client.fetch(.latest, configuration: configuration())
        #expect(metadata == Data("test response".utf8))
        let data = try await client.fetch(.asset(id: 200, size: 13), configuration: configuration())
        #expect(data == Data("test response".utf8))
        await #expect(throws: UpdateError.file) {
            try await client.fetch(.asset(id: 200, size: 12), configuration: configuration())
        }
        await #expect(throws: UpdateError.file) {
            try await client.fetch(.asset(id: 3, size: 20), configuration: configuration())
        }
    }

    @Test func reportsOnlySanitizedFailures() async throws {
        let client = GitHubHTTPS()
        let cases: [(Int64, UpdateError)] = [(1, .network), (2, .limit), (301, .release), (401, .unavailable),
                                             (403, .unavailable), (404, .unavailable), (429, .limit), (503, .network)]
        for (id, failure) in cases {
            await #expect(throws: failure) {
                try await client.fetch(.asset(id: id, size: 20), configuration: configuration())
            }
        }
    }
}
