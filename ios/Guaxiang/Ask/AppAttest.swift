import DeviceCheck
import Foundation

/// 跟 Apple 的 App Attest 要的四樣東西。測試換成假的，不用真機
protocol AttestService: Sendable {
    /// 這台機器做不做得了。模擬器不行
    var isSupported: Bool { get }
    func generateKey() async throws -> String
    /// 新金鑰的證明，只在註冊時用一次
    func attest(_ key: String, hash: Data) async throws -> Data
    /// 每個請求的簽名。金鑰失效（重裝、換機還原）會丟錯
    func sign(_ key: String, hash: Data) async throws -> Data
}

struct AppleAttest: AttestService {
    /// 畫面重畫時會一直問，記一次就好
    private static let supported: Bool = {
        #if targetEnvironment(simulator)
            return false
        #else
            return DCAppAttestService.shared.isSupported
        #endif
    }()

    var isSupported: Bool { Self.supported }

    func generateKey() async throws -> String {
        try await DCAppAttestService.shared.generateKey()
    }

    func attest(_ key: String, hash: Data) async throws -> Data {
        try await DCAppAttestService.shared.attestKey(key, clientDataHash: hash)
    }

    func sign(_ key: String, hash: Data) async throws -> Data {
        try await DCAppAttestService.shared.generateAssertion(key, clientDataHash: hash)
    }
}
