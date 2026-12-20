import Foundation

/// 版本號，逐段比數字：1.10 大於 1.9，1.2 等於 1.2.0。有一段不是數字就建不出來（當作比不了）
struct UpdateNoticeVersion: Comparable {
    /// 去掉結尾的 0，1.2 和 1.2.0 才會相等
    private let parts: [Int]

    init?(_ text: String) {
        var numbers: [Int] = []
        for piece in text.split(separator: ".", omittingEmptySubsequences: false) {
            guard !piece.isEmpty, piece.allSatisfy({ $0.isASCII && $0.isNumber }), let number = Int(piece) else {
                return nil
            }
            numbers.append(number)
        }
        while numbers.last == 0 {
            numbers.removeLast()
        }
        parts = numbers
    }

    static func < (left: UpdateNoticeVersion, right: UpdateNoticeVersion) -> Bool {
        left.parts.lexicographicallyPrecedes(right.parts)
    }

    /// 高一版的版本號，給測試開關假裝「有新版本」用：1.4 → 1.4.1
    var next: String {
        var numbers = parts
        while numbers.count < 3 {
            numbers.append(0)
        }
        numbers[numbers.count - 1] += 1
        return numbers.map(String.init).joined(separator: ".")
    }
}
