import Foundation
import Observation
import os

/// 更新提示的規則：什麼時候查、查到要不要提示、更新後要不要顯示新功能。畫面在 UpdateNoticeViews.swift
@MainActor
@Observable
final class UpdateNotice {
    /// 要提示的新版本；nil 就是沒有那張卡片
    private(set) var newVersion: AppStoreRelease?
    /// 更新後第一次打開要顯示的新功能
    var whatsNew: WhatsNewRelease?

    let config: UpdateNoticeConfig
    private let currentVersion: String
    private let defaults: UserDefaults
    private let now: () -> Date
    private let fetch: (URL) async throws -> Data
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "", category: "UpdateNotice")

    /// 後面四個參數只有單元測試會換掉
    init(
        config: UpdateNoticeConfig,
        currentVersion: String = UpdateNotice.installedVersion,
        defaults: UserDefaults = .standard,
        now: @escaping () -> Date = { Date() },
        fetch: @escaping (URL) async throws -> Data = AppStoreLookup.fetch
    ) {
        self.config = config
        self.currentVersion = currentVersion
        self.defaults = defaults
        self.now = now
        self.fetch = fetch
    }

    // MARK: - 存檔的 key

    /// 設定頁「產品更新」的開關，沒存過就是開
    var enabledKey: String {
        config.keyPrefix + ".enabled"
    }

    private var lastCheckKey: String {
        config.keyPrefix + ".lastCheck"
    }

    private var promptedVersionKey: String {
        config.keyPrefix + ".promptedVersion"
    }

    private var lastOpenedVersionKey: String {
        config.keyPrefix + ".lastOpenedVersion"
    }

    private var isEnabled: Bool {
        defaults.object(forKey: enabledKey) == nil || defaults.bool(forKey: enabledKey)
    }

    // MARK: - 新功能

    /// App 啟動時呼叫一次：比上次開的版本新、而且這一版有寫新功能，就顯示一次。全新安裝只記版本。不連網
    func recordLaunch() {
        let last = defaults.string(forKey: lastOpenedVersionKey) ?? config.versionBeforeModule()
        defaults.set(currentVersion, forKey: lastOpenedVersionKey)
        guard let last else {
            log.info("全新安裝，只記下版本 \(self.currentVersion, privacy: .public)")
            return
        }
        guard let old = UpdateNoticeVersion(last), let current = UpdateNoticeVersion(currentVersion), old < current
        else { return }
        whatsNew = currentRelease
        log.info("從 \(last, privacy: .public) 更新上來，有新功能可顯示：\(self.whatsNew != nil)")
    }

    /// 新功能頁按了「好」
    func dismissWhatsNew() {
        log.info("按了好，收起新功能頁")
        whatsNew = nil
    }

    private var currentRelease: WhatsNewRelease? {
        guard let current = UpdateNoticeVersion(currentVersion) else { return nil }
        return config.releases.first { UpdateNoticeVersion($0.version) == current && !$0.points.isEmpty }
    }

    // MARK: - 有新版本

    /// 畫面出現後呼叫：一天最多查一次（成功失敗都算），查不到就當沒事。
    /// 剛更新完、正在看新功能的那次不查
    func checkAppStore() async {
        guard isEnabled, whatsNew == nil, newVersion == nil else { return }
        let last = defaults.object(forKey: lastCheckKey) as? Date
        if let last, Calendar.current.isDate(last, inSameDayAs: now()) {
            log.info("今天查過了，不查")
            return
        }
        guard let url = AppStoreLookup.url(bundleID: config.bundleID, country: config.country) else { return }
        defaults.set(now(), forKey: lastCheckKey)
        log.info("查 App Store 最新版本")
        guard let data = try? await fetch(url),
              let found = AppStoreLookup.parse(data, country: config.country)
        else {
            log.info("沒查到，這次略過")
            return
        }
        offer(found)
    }

    /// 比現在的版本新、而且沒為這一版（或更新的）提示過，才提示
    private func offer(_ found: AppStoreRelease) {
        guard isEnabled, whatsNew == nil, newVersion == nil,
              let latest = UpdateNoticeVersion(found.version),
              let current = UpdateNoticeVersion(currentVersion), latest > current
        else {
            log.info("App Store 是 \(found.version, privacy: .public)，不用提示")
            return
        }
        let prompted = defaults.string(forKey: promptedVersionKey).flatMap { UpdateNoticeVersion($0) }
        if let prompted, latest <= prompted {
            log.info("\(found.version, privacy: .public) 提示過了")
            return
        }
        defaults.set(found.version, forKey: promptedVersionKey)
        newVersion = found
    }

    /// 按了前往、之後再說、關閉，或在設定頁關掉開關
    func dismissNewVersion() {
        newVersion = nil
    }

    // MARK: - 測試開關（只在 Debug 和 TestFlight）

    // TestFlight 裝的版本，收據檔名是 sandboxReceipt；App Store 下載的是 receipt。
    // 不用 StoreKit 的 AppTransaction：它可能要連網，還可能跳出 Apple 帳號登入
    #if DEBUG
        static let showsTestTools = true
    #else
        static let showsTestTools = Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
    #endif

    /// 假裝 App Store 高一版，馬上提示。不寫紀錄，真的出那一版時才照樣會提示
    func simulateNewVersion() {
        guard let current = UpdateNoticeVersion(currentVersion), let page = config.appStoreURL else { return }
        newVersion = AppStoreRelease(version: current.next, pageURL: page)
    }

    /// 假裝剛更新完，馬上顯示新功能；這一版還沒寫就用示範文字
    func simulateJustUpdated() {
        newVersion = nil
        whatsNew = currentRelease ?? WhatsNewRelease(version: currentVersion, points: [
            WhatsNewRelease.Point(icon: "sparkles", text: UpdateNoticeText.testSample),
        ])
    }

    /// 清掉查詢日期、提示過的版本、上次開的版本；開關不動
    func clearRecords() {
        for key in [lastCheckKey, promptedVersionKey, lastOpenedVersionKey] {
            defaults.removeObject(forKey: key)
        }
    }

    nonisolated static var installedVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }
}
