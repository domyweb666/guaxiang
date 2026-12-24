import Foundation

/// 瓜相的印章清單。別的蔬菜 app 搬這套時，換掉這一個檔就好。
/// 都是紀念型：記下做過的事。不數連續天數、不靠運氣、不催你回來（豆鍵 2026-12-09 定的規矩）
enum AchievementCatalog {
    /// 計數的名字。散在各畫面記一筆的地方用這些，不手打字串
    enum Counter {
        static let scans = "scans"
        static let scanDays = "scanDays"
        static let hairline = "hairline"
        static let sample = "sample"
        static let sections = "sections"
        static let bookNotes = "bookNotes"
        static let unseen = "unseen"
        static let diagram = "diagram"
        static let questions = "questions"
        static let profile = "profile"
        static let seal = "seal"
        static let reportDays = "reportDays"
    }

    static let scan = "掃臉"
    static let read = "讀相書"
    static let ask = "問古書"
    static let secret = "藏起來的"

    static let categories = [scan, read, ask, secret]

    static let all: [Achievement] = [
        Achievement(
            "first-scan", mark: "開", name: "開卷", how: "掃過一次自己的臉", memo: "你的第一份相書，從這天開始。",
            category: scan, counter: Counter.scans),
        Achievement(
            "three-days", mark: "三", name: "三回", how: "在三個不同的日子掃過臉", memo: "不同的日子、不同的光線，看到的你也會差一點。",
            category: scan, counter: Counter.scanDays, goal: 3),
        Achievement(
            "hairline", mark: "髮", name: "定髮際", how: "掃完自己拉過髮際線", memo: "有了髮際線，上段才量得出來。",
            category: scan, counter: Counter.hairline),
        Achievement(
            "sample", mark: "樣", name: "先看樣子", how: "看過一份範例報告", memo: "先看過範例，知道報告長什麼樣子。",
            category: read, counter: Counter.sample),
        Achievement(
            "sections", mark: "遍", name: "翻遍", how: "運勢、五官、三段都看過", memo: "這份相書的三區，你都翻過了。",
            category: read, counter: Counter.sections, goal: 3),
        Achievement(
            "book-notes", mark: "原", name: "讀原文", how: "打開過 5 段古書原文", memo: "古書怎麼寫的，你看過了。",
            category: read, counter: Counter.bookNotes, goal: 5),
        Achievement(
            "unseen", mark: "缺", name: "也看沒看的", how: "打開過「這次沒看的」", memo: "量不到的地方，報告照實寫了。",
            category: read, counter: Counter.unseen),
        Achievement(
            "diagram", mark: "線", name: "看線條", how: "打開過標註圖", memo: "這些點和線，就是量你的地方。",
            category: read, counter: Counter.diagram),
        Achievement(
            "first-question", mark: "問", name: "頭一問", how: "問古書問了第一題", memo: "第一個問題問出去了。",
            category: ask, counter: Counter.questions),
        Achievement(
            "profile", mark: "名", name: "自我介紹", how: "在設定裡填了簡介", memo: "回答會照你的情況講。",
            category: ask, counter: Counter.profile),
        Achievement(
            "seal", mark: "印", name: "蓋章", how: "長按報告封面的印章", memo: "這枚章，是你自己蓋的。",
            category: secret, counter: Counter.seal, secret: true),
        Achievement(
            "report-days", mark: "閱", name: "常翻", how: "在七個不同的日子打開過自己的報告", memo: "翻了七天，不用連續。",
            category: secret, counter: Counter.reportDays, goal: 7, secret: true)
    ]
}
