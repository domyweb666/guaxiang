import Foundation

/// 掃描收滿蓋印的規則，不碰畫面：收滿蓋一次、只前進一次、離開或被打斷之後不會自己換頁。
struct ScanSealGate: Equatable {
    enum Phase: Equatable {
        /// 還在收畫面
        case scanning
        /// 印蓋下去了，等一下自動往下走
        case sealing
        /// 印蓋了，但中間離開過 app 或相機出錯：不自動走，等人點一下
        case held
        /// 已經往下走了，或按了取消
        case closed
    }

    private(set) var phase = Phase.scanning

    /// 畫面上看得到印
    var sealed: Bool { phase == .sealing || phase == .held }

    /// 收滿了。回傳要不要蓋（同一次掃描只蓋一次）。active 是 false：app 不在前景，蓋了就停著等人點
    mutating func stamp(active: Bool) -> Bool {
        guard phase == .scanning else { return false }
        phase = active ? .sealing : .held
        return true
    }

    /// 切到背景、來電、相機出錯。回傳這一下有沒有停住自動前進
    mutating func hold() -> Bool {
        guard phase == .sealing else { return false }
        phase = .held
        return true
    }

    /// 往下一頁。時間到和點一下都走這裡，先到的那個算數，之後一律不准
    mutating func advance(byTap: Bool) -> Bool {
        guard phase == .sealing || (phase == .held && byTap) else { return false }
        phase = .closed
        return true
    }

    /// 取消、離開這一頁
    mutating func close() {
        phase = .closed
    }
}
