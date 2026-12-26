import Foundation

/// 跟伺服器對一次帳：問剩幾題，順便把還沒記帳的題包送過去，一次最多兩包，送到沒有為止。
/// 帳本在伺服器：題包要伺服器認了帳、或說了不收，才跟 Apple 說收到。說了之後 Apple 就不會再送這筆來，
/// 沒記到就等於白買，所以伺服器兩樣都沒說的一律留著，下次再送。
/// StoreKit 的東西換成 Held，測試不用真的買
@MainActor
struct PackSync {
    /// 手上的一筆題包交易。jws 是 Apple 簽過的那串字，只送給伺服器，不存、不印
    struct Held: Equatable {
        let id: String
        let jws: String
        /// 退款了
        var revoked = false
        /// 還沒跟 Apple 說收到
        var open = true
    }

    let held: [Held]
    /// 對帳之前手機上記著的題包（PackLedger）。伺服器沒有、手機也拿不出憑證的，從這裡面挑出來處理
    var known: Set<String> = []
    /// 問伺服器剩幾題，帶上這幾包的憑證
    let left: ([String]) async throws -> Quota
    /// 跟 Apple 說收到
    let finish: (Held) async -> Void

    /// 每一包這次只送一次，送完還沒認的不會一直重送，所以一定會停。中途連不到就丟錯，認過的已經記好了
    func run() async throws {
        var tried: Set<String> = []
        var finished: Set<String> = []
        while true {
            let batch = Self.next(held, tried: tried)
            let quota = try await left(batch.map(\.jws))
            tried.formUnion(batch.map(\.id))
            await book(quota, sent: batch, finished: &finished)
            if Self.next(held, tried: tried).isEmpty { return }
        }
    }

    /// 下一次要送的那幾包。規則在 Paywall.packsDue
    static func next(_ held: [Held], tried: Set<String> = []) -> [Held] {
        // 太長的伺服器不收，送了整包會被退回
        let sendable = held.filter { !$0.jws.isEmpty && $0.jws.utf8.count <= AskServer.receiptLimit }
        let due = Paywall.packsDue(
            held: sendable.map(\.id),
            revoked: Set(sendable.filter(\.revoked).map(\.id)),
            open: Set(sendable.filter(\.open).map(\.id)),
            acked: PackAcks.ids, rejected: PackRejects.ids, silent: PackSilent.ids, booked: QuotaStore.value?.packs)
        return due.filter { !tried.contains($0) }.prefix(Paywall.packSendLimit).compactMap { id in
            sendable.first { $0.id == id }
        }
    }

    /// 伺服器回了題數：存起來，認了帳的、不收的跟 Apple 說收到（這次沒送、但帳上已經有的也一起結）
    private func book(_ quota: Quota, sent: [Held], finished: inout Set<String>) async {
        // 以前認過帳、現在帳上沒有、手機也拿不出憑證的
        let gone = known.subtracting(quota.packs).subtracting(held.map(\.id))
        let refunded = gone.intersection(PackAcks.ids)
        // 不收的在這裡面從手機的帳拿掉、記進拒收清單
        Paywall.accept(quota)
        let booked = Set(quota.packs)
        PackAcks.add(booked)
        let rejected = PackRejects.ids
        // 帳上的全部記到手機，不管手機列不列得出來（iOS 17 列不出說過收到的）：
        // 完整版退款之後，手機靠這個知道還有題包可以用。退款的不記，帳上沒了的拿掉
        let revoked = Set(held.filter(\.revoked).map(\.id))
        let ledger = PackLedger.ids.union(booked).subtracting(revoked).subtracting(refunded)
        if ledger != PackLedger.ids { PackLedger.set(ledger) }
        // 送了卻沒說、或根本沒得送的：先不算題數，不然畫面一直以為還有題數
        PackSilent.remove(booked)
        PackSilent.add(Set(sent.map(\.id)).union(gone.subtracting(refunded)).subtracting(booked).subtracting(rejected))
        for pack in held {
            if rejected.contains(pack.id) {
                if pack.open, finished.insert(pack.id).inserted { await finish(pack) }
            } else if booked.contains(pack.id), !pack.revoked {
                // 退款的等伺服器也說不收了才結
                if pack.open, finished.insert(pack.id).inserted { await finish(pack) }
            }
        }
    }
}
