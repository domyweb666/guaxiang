import Foundation

/// 蓋印、開卷這種「先這樣、等一下再那樣」的停頓
enum Beat {
    /// 等幾秒。等的途中被取消（跳過、離開這一頁）就回 false，後面的事不要再做
    static func rest(_ seconds: Double) async -> Bool {
        try? await Task.sleep(for: .seconds(seconds))
        return !Task.isCancelled
    }

    /// 雲端截圖檢查用：蓋印和開卷停住的時候多停幾秒，測試才來得及點。正式版永遠是 0
    static var linger: Double {
        #if DEBUG
            return max(0, UserDefaults.standard.double(forKey: "shotLinger"))
        #else
            return 0
        #endif
    }
}
