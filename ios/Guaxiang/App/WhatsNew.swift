/// 瓜相各版的新功能。更新後第一次打開會顯示這一版的（規則在 UpdateNotice/）。
///
/// 每次發版：在 releases 最上面加一段，version 寫 ios/project.yml 的 MARKETING_VERSION，最多 3 點：
///
///     WhatsNewRelease(version: "0.3.0", points: [
///         WhatsNewRelease.Point(icon: "SF Symbol 名稱", text: "一兩句話"),
///     ]),
///
/// 沒有寫的版本，更新後就不會跳（小修正不用寫）
enum WhatsNew {
    /// 新的在前
    static let releases = [
        WhatsNewRelease(
            version: "0.2.0",
            points: [
                WhatsNewRelease.Point(
                    icon: "calendar",
                    text: "報告多了「每一年」，看今年和後面十年走到臉上哪裡。要先到設定的「自我介紹」填生日。"
                ),
                WhatsNewRelease.Point(
                    icon: "seal",
                    text: "多了 12 個印章，掃臉、看報告、問古書的時候會拿到，都放在設定最上面。"
                ),
                WhatsNewRelease.Point(
                    icon: "bubble.left",
                    text: "設定頁多了「支援對話」。哪裡壞了、想要什麼功能，直接寫給多米，也可以放截圖。"
                )
            ])
    ]
}
