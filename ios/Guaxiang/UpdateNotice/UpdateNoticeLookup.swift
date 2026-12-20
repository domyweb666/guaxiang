import Foundation

/// App Store 上的那一版
struct AppStoreRelease: Equatable {
    let version: String
    /// App Store 頁面
    let pageURL: URL
}

/// 問 App Store 最新版本（iTunes Lookup API）。只帶 bundle id 和國家，不帶任何使用者資料
enum AppStoreLookup {
    private struct Response: Decodable {
        let results: [Item]
    }

    private struct Item: Decodable {
        let version: String
        let trackViewUrl: String?
        let trackId: Int?
    }

    static func url(bundleID: String, country: String) -> URL? {
        var parts = URLComponents(string: "https://itunes.apple.com/lookup")
        parts?.queryItems = [
            URLQueryItem(name: "bundleId", value: bundleID),
            URLQueryItem(name: "country", value: country),
        ]
        return parts?.url
    }

    /// 還沒上架、這一區沒有、格式不對，都回 nil
    static func parse(_ data: Data, country: String) -> AppStoreRelease? {
        guard let item = (try? JSONDecoder().decode(Response.self, from: data))?.results.first else {
            return nil
        }
        let fallback = item.trackId.flatMap { URL(string: "https://apps.apple.com/\(country)/app/id\($0)") }
        guard let page = item.trackViewUrl.flatMap({ URL(string: $0) }) ?? fallback else {
            return nil
        }
        return AppStoreRelease(version: item.version, pageURL: page)
    }

    /// 逾時 10 秒；不留快取和 cookie
    static func fetch(_ url: URL) async throws -> Data {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 10
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return data
    }
}
