import SwiftUI
import UIKit

/// 問古書：單純的對話。回答只准引用這份報告，每一句都有依據；跑題和健康的問題顯示寫死的句子。
/// 兩種用法：報告視窗裡（embedded，導覽列是視窗的）、首頁的 sheet
struct AskView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    private let report: Report
    private let embedded: Bool
    /// 報告視窗裡現在是不是停在這一格。別的格子疊在上面時，導覽列的按鈕要收起來
    private let active: Bool

    @StateObject private var chat: AskChat
    @ObservedObject private var shop = Purchases.shared
    @State private var showPaywall = false
    /// 買題包沒買成的原因
    @State private var packLine: String?
    /// 題數問完還按送出：捲到下面那張卡
    @State private var nudge = 0
    @AppStorage(Storage.Keys.aiConsent) private var consent = false
    @State private var profile = Profile()
    @State private var question = ""
    @State private var sheet: AskSheet?
    /// 等使用者同意之後才要送的那一題
    @State private var pending: Pending?
    @State private var confirmClear = false
    @State private var atBottom = true
    /// 鍵盤出來之前是不是在看最新的一則
    @State private var pinned = true
    @FocusState private var typing: Bool
    /// 開通了沒。要讀鑰匙圈，打開這一頁時讀一次，不要每次重畫都讀
    @State private var ready = true
    /// 輸入框上方的小籤。對話變了才重算，打字時不重新解析回答
    @State private var chips = Chips()

    private enum Pending {
        case ask(String)
        case retry(UUID)
    }

    /// 小籤：起手題，或回答完的追問（前面有轉彎箭頭）
    private struct Chips: Equatable {
        var list: [String] = []
        var follow = false
    }

    private static let space = "ask.scroll"
    private static let content = "ask.content"
    private static let card = "ask.card"

    /// 從首頁起手題點進來：先填進輸入框，送不送由使用者按（同意流程照舊）
    private let initialQuestion: String?

    init(report: Report, embedded: Bool = false, active: Bool = true, initialQuestion: String? = nil) {
        self.initialQuestion = initialQuestion
        self.report = report
        self.embedded = embedded
        self.active = active
        _chat = StateObject(wrappedValue: AskChat(report: report))
    }

    var body: some View {
        if embedded {
            page
        } else {
            NavigationStack {
                page
                    .navigationTitle("問古書")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) { Button("關閉") { dismiss() } }
                    }
            }
        }
    }

    private var page: some View {
        conversation
            .background(Theme.canvas.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) { inputBar }
            .toolbar {
                if active, !chat.entries.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            confirmClear = true
                        } label: {
                            Image(systemName: "square.and.pencil")
                        }
                        .accessibilityLabel("開新對話")
                    }
                }
            }
            .alert("要開新對話嗎？", isPresented: $confirmClear) {
                Button("清掉，開新的", role: .destructive) { chat.clear() }
                Button("先不用", role: .cancel) {}
            } message: {
                Text("這一串問答會清掉，救不回來。")
            }
            // 掛在自己身上：在報告視窗裡，掛到外層會被視窗擋住、跳不出來
            .sheet(item: $sheet, onDismiss: sheetClosed) { which in
                switch which {
                case .consent:
                    AskConsentSheet {
                        consent = true
                        sheet = nil
                    }
                case .evidence(let evidence, let number):
                    EvidenceSheet(evidence: evidence, number: number)
                case .profile:
                    NavigationStack {
                        ProfileView()
                            .toolbar {
                                ToolbarItem(placement: .topBarTrailing) {
                                    Button("完成") { sheet = nil }.fontWeight(.semibold)
                                }
                            }
                    }
                }
            }
            .background(Color.clear.sheet(isPresented: $showPaywall) { PaywallView() })
            .onChange(of: shop.full) { refreshChips() }
            .onAppear(perform: reloadProfile)
            // 打開這一頁時問一次伺服器還剩幾題（換手機、重裝後題數從這裡回來）
            .task { await shop.syncQuota() }
            .onAppear {
                if let initialQuestion, question.isEmpty, chat.entries.isEmpty { question = initialQuestion }
            }
            // 送出時 busy 已經是 true，不換；回答回來、清掉、沒問成時才換
            .onChange(of: chat.entries) { refreshChips() }
    }

    // MARK: 對話

    private var conversation: some View {
        GeometryReader { outer in
            ScrollViewReader { proxy in
                ScrollView {
                    Group {
                        if chat.entries.isEmpty {
                            greeting.frame(maxWidth: .infinity, minHeight: outer.size.height)
                        } else {
                            VStack(alignment: .leading, spacing: Theme.section) {
                                disclaimer
                                ForEach(chat.entries) { row(chat.shown($0)) }
                                if Paywall.questionsLeft == 0 { noQuestions.id(Self.card) }
                                if typeSize.isAccessibilitySize { chipColumn }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, Theme.group)
                        }
                    }
                    .padding(.horizontal, Theme.screenMargin)
                    .background(
                        GeometryReader { inner in
                            let bottom = inner.frame(in: .named(Self.space)).maxY
                            Color.clear.onChange(of: bottom <= outer.size.height + Theme.chatSlack, initial: true) {
                                _, near in atBottom = near
                            }
                        }
                    )
                    .id(Self.content)
                }
                .coordinateSpace(.named(Self.space))
                .scrollDismissesKeyboard(.interactively)
                .onAppear { toBottom(proxy, animated: false) }
                // 自己剛送出：一定捲到最新
                .onChange(of: chat.entries.count) { toBottom(proxy) }
                .onChange(of: nudge) { toBottom(proxy, card: true) }
                // 回答來了：還在看最新的才跟著捲，往上翻舊的不拉回來
                .onChange(of: chat.busy) { _, busy in
                    guard !busy else { return }
                    refreshChips()
                    if atBottom { toBottom(proxy) }
                    if active, chat.entries.last?.reply != nil {
                        AccessibilityNotification.Announcement("回答好了").post()
                    }
                }
                .onChange(of: typing) { _, on in
                    if on { pinned = atBottom }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                    if typing, pinned { toBottom(proxy) }
                }
            }
        }
    }

    /// 捲到最新的一則。最大字級時一則比視窗高、下面還有小籤，捲到底只看得到小籤，
    /// 所以改成那一則（card：題數用完的那張卡）的開頭對齊上緣
    private func toBottom(_ proxy: ScrollViewProxy, animated: Bool = true, card: Bool = false) {
        guard let last = chat.entries.last else { return }
        let large = typeSize.isAccessibilitySize
        // 等新的一則排好版再捲
        DispatchQueue.main.async {
            withAnimation(animated && !reduceMotion ? Theme.change : nil) {
                if large, card {
                    proxy.scrollTo(Self.card, anchor: .top)
                } else if large {
                    proxy.scrollTo(last.id, anchor: .top)
                } else {
                    proxy.scrollTo(Self.content, anchor: .bottom)
                }
            }
        }
    }

    private var greeting: some View {
        VStack(spacing: Theme.section) {
            if Paywall.questionsLeft == 0 {
                // 不能打字問的時候，「直接打就好」那兩行不放：這張卡排最上面，按鈕一打開就看得到
                noQuestions
            } else {
                VStack(spacing: Theme.item) {
                    Text("想問哪裡？").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text("古書怎麼說你的臉，直接打就好。")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                }
                .multilineTextAlignment(.center)
            }
            if typeSize.isAccessibilitySize { chipColumn }
            abilities
            disclaimer
            if !ready { notReady }
        }
        .padding(.vertical, Theme.group)
    }

    /// AI 能幫你做什麼、不做什麼（改版 2026-12-12，多米：放入 AI，看看能幹嘛）。
    /// 只講這個 app 真的做得到的：回答都照你的報告和古書條文，不另外編
    private var abilities: some View {
        Card {
            CardBlock(divider: false) {
                Text("可以這樣用").font(.headline)
                ForEach(report.hasLocks ? AskAbility.canFree : AskAbility.can, id: \.self) { line in bullet(line) }
            }
            CardBlock {
                Text("這些不回答").font(.headline)
                ForEach(AskAbility.cannot, id: \.self) { line in bullet(line) }
            }
            CardBlock {
                Note(AskAbility.quick)
            }
        }
    }

    /// 不能自己打字問：沒買的帶去看完整版，買了用完的可以再買一包。現成的小籤照樣能點
    private var noQuestions: some View {
        Card {
            CardBlock(divider: false) {
                if Paywall.needsFull {
                    Text("自己打字問在完整版裡").font(.headline).accessibilityAddTraits(.isHeader)
                    Text("買完整版可以問 \(Paywall.includedQuestions) 題。下面這幾題直接從報告回答，不算題數，可以點。")
                        .fixedSize(horizontal: false, vertical: true)
                    PaywallButton { openPaywall() }.padding(.top, Theme.tight)
                } else {
                    Text("題數用完了").font(.headline).accessibilityAddTraits(.isHeader)
                    Text("再買 \(Paywall.packQuestions) 題可以繼續問。下面這幾題直接從報告回答，不算題數，還可以點。")
                        .fixedSize(horizontal: false, vertical: true)
                    if let packLine {
                        Text(packLine).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    }
                    PackButton { packLine = $0 }.padding(.top, Theme.tight)
                }
            }
        }
    }

    private func openPaywall() {
        typing = false
        showPaywall = true
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.item) {
            Text("・").accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    /// 免責句：只在對話最上面放一次
    private var disclaimer: some View {
        Text("只根據你的報告回答・\(Disclaimer.short)")
            .font(.caption)
            .foregroundStyle(Theme.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Theme.group)
            .padding(.vertical, Theme.tight)
            .background(Theme.fill, in: RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous))
            .frame(maxWidth: .infinity)
    }

    private var notReady: some View {
        VStack(spacing: Theme.tight) {
            Note("問古書還沒開通，自己打的題目現在還不能問。下面小籤的常問問題可以直接看。", warn: true)
            #if DEVTOOLS
                Note("開發測試：到設定 → 開發工具，連電腦的 Claude CLI 或貼金鑰。")
            #endif
        }
        .multilineTextAlignment(.center)
    }

    /// 每一則抽成自己的畫面、內容沒變就不重算：拖視窗、鍵盤升降、打字時，舊的回答不再重新解析
    private func row(_ entry: ChatEntry) -> some View {
        ChatRow(
            entry: entry,
            busy: chat.busy,
            // 流年鎖著的時候填了生日也看不到，不叫人去填
            hasAge: profile.currentAge() != nil || report.hasLocks,
            sells: report.hasLocks && entry.onlyLocked,
            opened: !report.hasLocks && entry.onlyLocked,
            showEvidence: { found, number in
                typing = false
                sheet = .evidence(found, number)
            },
            fillBirthday: {
                typing = false
                sheet = .profile
            },
            retry: { retry(entry.id) },
            openPaywall: openPaywall,
            again: {
                chat.remove(entry.id)
                submit(entry.q)
            }
        )
        .equatable()
    }

    // MARK: 小籤

    /// 剛開始放起手題；回答完換成跟這題用到的依據有關的追問。追問挑不到就照舊放還沒問過的起手題
    private func refreshChips() {
        guard !chat.busy else { return }
        // 買了之後，之前只回「在完整版裡」的那幾題不算問過
        let asked = chat.entries.filter { report.hasLocks || !$0.onlyLocked }.map(\.q)
        if let last = chat.entries.last(where: { $0.reply != nil }).map(chat.shown), let reply = last.reply {
            let ids = Set(last.pack.map(\.id))
            let keys = AskReply.citeOrder(reply.pieces(validIDs: ids)).compactMap { id in
                last.pack.first(where: { $0.id == id })?.key
            }
            let follow = AskSuggestions.followUps(cited: keys, report: report, profile: profile, asked: asked)
            if !follow.isEmpty {
                chips = Chips(list: follow, follow: true)
                return
            }
        }
        let starters = AskSuggestions.list(report: report, profile: profile).filter { !asked.contains($0) }
        chips = Chips(list: starters, follow: false)
    }

    @ViewBuilder
    private var chipRow: some View {
        if !chips.list.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: Theme.item) {
                    ForEach(chips.list, id: \.self) { text in
                        SuggestionChip(text: text, follow: chips.follow, disabled: chat.busy) { submit(text) }
                    }
                }
                .padding(.horizontal, Theme.screenMargin)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(chips.follow ? "可以接著問" : "可以這樣問")
        }
    }

    /// 最大字級時小籤一顆就快兩百點高，跟輸入框一起釘在下面會把半高的視窗佔滿，
    /// 看不到回答也看不到購買的按鈕。改成直的放在對話裡，跟著捲
    @ViewBuilder
    private var chipColumn: some View {
        if !chips.list.isEmpty {
            VStack(alignment: .leading, spacing: Theme.item) {
                ForEach(chips.list, id: \.self) { text in
                    SuggestionChip(text: text, follow: chips.follow, disabled: chat.busy) { submit(text) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(chips.follow ? "可以接著問" : "可以這樣問")
        }
    }

    // MARK: 輸入列

    private var inputBar: some View {
        VStack(alignment: .leading, spacing: Theme.item) {
            // 跟輸入框一起，鍵盤拉起來也還在
            if !typeSize.isAccessibilitySize { chipRow }
            VStack(alignment: .leading, spacing: Theme.tight) {
                HStack(alignment: .bottom, spacing: Theme.item) {
                    field
                    Button {
                        if chat.busy { chat.stop() } else { submit(question) }
                    } label: {
                        Image(systemName: chat.busy ? "stop.fill" : "arrow.up")
                            .font(.system(size: Theme.touchIcon, weight: .semibold))
                            .foregroundStyle(canPress ? Theme.onAccent : Theme.secondary)
                            .frame(width: Theme.touch, height: Theme.touch)
                            .background(canPress ? Theme.accent : Theme.separator)
                            .clipShape(Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(PressStyle())
                    .disabled(!canPress)
                    .accessibilityLabel(chat.busy ? "停止" : "送出")
                }
                if (question as NSString).length >= Prompt.Limits.question { Note("最多 300 字。") }
                // 最大字級時輸入框裡放不下，改放下面
                if typeSize.isAccessibilitySize, let note = Paywall.questionsNote { Note(note) }
            }
            .padding(.horizontal, Theme.screenMargin)
        }
        .padding(.vertical, Theme.item)
        .background(Theme.canvas)
    }

    /// 輸入框。還能問幾題放在框的右邊，送出前就看得到
    private var field: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.item) {
            // 位置窄，提示字要短：最大字級配最窄的手機也放得下
            TextField("想問什麼", text: $question, axis: .vertical)
                .lineLimit(1...5)
                .focused($typing)
                .onChange(of: question) { _, text in
                    let clipped = Prompt.clip(text, Prompt.Limits.question)
                    if clipped != text { question = clipped }
                }
            if let note = Paywall.questionsNote, question.isEmpty, !typeSize.isAccessibilitySize {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(Theme.secondary)
                    .fixedSize()
                    .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, Theme.cardPad)
        .padding(.vertical, Theme.rowPadV)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: Theme.bubbleRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.bubbleRadius, style: .continuous)
                .strokeBorder(Theme.separator, lineWidth: Theme.hairline)
                .allowsHitTesting(false)
        )
    }

    private var canPress: Bool {
        chat.busy || !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: 送出

    private func submit(_ raw: String) {
        let text = Prompt.clip(raw.trimmingCharacters(in: .whitespacesAndNewlines), Prompt.Limits.question)
        guard !text.isEmpty, !chat.busy else { return }
        question = ""
        typing = false
        // 常問的那幾題直接從報告回答，不連網，所以不用先同意
        if chat.answerLocally(text) { return }
        start(.ask(text))
    }

    private func retry(_ id: UUID) {
        guard !chat.busy else { return }
        start(.retry(id))
    }

    /// 第一次要先同意。還沒開通的直接送，會在原地寫原因，不用先問同意
    private func start(_ next: Pending) {
        var again: UUID?
        if case .retry(let id) = next { again = id }
        if chat.blocked(again) {
            // 沒題數了：打的字留著，帶去看下面那張卡
            if case .ask(let text) = next { question = text }
            nudge += 1
            AccessibilityNotification.Announcement(Paywall.outOfQuestions).post()
            return
        }
        if AskClient.isReady, !consent {
            pending = next
            sheet = .consent
            return
        }
        switch next {
        case .ask(let text): chat.send(text)
        case .retry(let id): chat.retry(id)
        }
    }

    private func sheetClosed() {
        reloadProfile()
        guard let next = pending else { return }
        pending = nil
        if consent {
            start(next)
        } else if case .ask(let text) = next {
            // 沒同意：題目放回輸入框，不會不見
            question = text
        }
    }

    private func reloadProfile() {
        profile = Storage.shared.load(Profile.self, from: .profile) ?? Profile()
        ready = AskClient.isReady
        refreshChips()
    }
}

/// 問古書會跳出來的頁
enum AskSheet: Identifiable {
    case consent
    /// 那一條依據，和它在這則回答裡是第幾個（①②）
    case evidence(Evidence, Int)
    case profile

    var id: String {
        switch self {
        case .consent: return "consent"
        case .evidence(let e, _): return "evidence-" + e.id
        case .profile: return "profile"
        }
    }
}

/// 問古書開頭那張「可以這樣用」的字
enum AskAbility {
    static let can = [
        "報告裡哪一句看不懂，叫它用白話再講一次",
        "問某一項古書原文怎麼寫、出自哪本書",
        "把兩項放在一起問，例如五官和三段",
        "填了生日，問今年和接下來幾年走到臉上哪裡"
    ]
    /// 沒買完整版時，三段、流年那兩句換掉
    static let canFree = [
        "報告裡哪一句看不懂，叫它用白話再講一次",
        "問臉形、五官的古書原文怎麼寫、出自哪本書",
        "把兩項放在一起問，例如臉形和五官"
    ]
    static let cannot = [
        "身體、壽命、意外",
        "哪一天適合做什麼",
        "別人的臉、照片裡的人"
    ]
    static let quick = "下面小籤是常問的問題，點了直接從你的報告回答，不連網、不算題數。"
    static let localNote = "直接從你的報告回答，沒有連網，不算題數。"
}

/// Theme 還沒有的值，先放這裡（請主對話考慮搬進 Theme）
private enum AskLook {
    /// 上標 ①② 往上抬多少：內文字級為準，跟著字級放大
    static let citeRaise: CGFloat = 6
}

/// 一則問答。只比資料不比閉包：資料沒變，SwiftUI 就跳過這一則的 body
private struct ChatRow: View, Equatable {
    let entry: ChatEntry
    let busy: Bool
    let hasAge: Bool
    /// 回答在完整版裡，下面放購買鈕
    let sells: Bool
    /// 之前說在完整版裡，現在買了：可以再問一次
    let opened: Bool
    let showEvidence: (Evidence, Int) -> Void
    let fillBirthday: () -> Void
    let retry: () -> Void
    let openPaywall: () -> Void
    let again: () -> Void

    static func == (a: ChatRow, b: ChatRow) -> Bool {
        a.entry == b.entry && a.busy == b.busy && a.hasAge == b.hasAge && a.sells == b.sells
            && a.opened == b.opened
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.group) {
            HStack(spacing: 0) {
                Spacer(minLength: Theme.bubbleInset)
                Text(entry.q)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Theme.cardPad)
                    .padding(.vertical, Theme.rowPadV)
                    .background(Theme.accentSoft)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.bubbleRadius, style: .continuous))
                    .contentShape(
                        .contextMenuPreview, RoundedRectangle(cornerRadius: Theme.bubbleRadius, style: .continuous)
                    )
                    .contextMenu { Self.copyButton(entry.q) }
                    .accessibilityLabel("你問：\(entry.q)")
            }
            if let reply = entry.reply {
                answer(reply)
            } else if let error = entry.error {
                failed(error)
            } else {
                Flipping()
            }
        }
    }

    private func answer(_ reply: AskReply) -> some View {
        let ids = Set(entry.pack.map(\.id))
        // 編號檢查在 pieces(validIDs:)：不存在的編號這裡已經拿掉了
        let pieces = AskReply.punctuationFirst(AskReply.collapsed(reply.pieces(validIDs: ids)))
        let order = AskReply.citeOrder(pieces)
        let cited: [Cited] = order.enumerated().compactMap { i, id in
            entry.pack.first(where: { $0.id == id }).map { Cited(number: i + 1, evidence: $0) }
        }
        let plain = pieces.reduce(into: "") { out, piece in
            if case .text(let text) = piece { out += text }
        }
        return VStack(alignment: .leading, spacing: Theme.group) {
            Text(Self.attributed(pieces, order: order))
                .foregroundStyle(Theme.ink)
                .lineSpacing(Theme.tight)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                // 旁白把上標念成「依據一」；要看原文用下面的出處小卡
                .accessibilityLabel(Text(Self.spoken(pieces, order: order)))
                .contextMenu { Self.copyButton(plain) }
                .environment(
                    \.openURL,
                    OpenURLAction { url in
                        let id = url.lastPathComponent
                        if let found = entry.pack.first(where: { $0.id == id }), let i = order.firstIndex(of: id) {
                            showEvidence(found, i + 1)
                        }
                        return .handled
                    })
            if !cited.isEmpty {
                CardFlow(spacing: Theme.item) {
                    ForEach(cited) { item in
                        SourceCard(number: item.number, evidence: item.evidence) {
                            showEvidence(item.evidence, item.number)
                        }
                    }
                }
            }
            if sells { PaywallButton(open: openPaywall) }
            if opened { Button("完整版打開了，再問一次", action: again).buttonStyle(.ghost).disabled(busy) }
            if entry.local == true { Note(AskAbility.localNote) }
            if needsBirthday(reply) {
                Button("去填生日", action: fillBirthday).buttonStyle(.ghost)
                Note("流年要知道幾歲才對得上。生日只留在手機，傳出去的只有年紀。")
            }
        }
    }

    /// 問到今年怎樣，又沒填生日
    private func needsBirthday(_ reply: AskReply) -> Bool {
        guard reply.kind == .answer || reply.kind == .nodata else { return false }
        return !hasAge && LiunianQuestion.matches(entry.q)
    }

    private func failed(_ error: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.tight) {
            Note(error, warn: true)
            Button(action: retry) {
                Label("重試", systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(busy ? Theme.secondary : Theme.accent)
                    .frame(minHeight: Theme.touch)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .disabled(busy)
        }
    }

    static func copyButton(_ text: String) -> some View {
        Button {
            UIPasteboard.general.string = text
        } label: {
            Label("複製", systemImage: "doc.on.doc")
        }
    }

    /// 回答的字：依據標成句尾標點後面的上標 ①②，點了看那一條
    static func attributed(_ pieces: [AnswerPiece], order: [String]) -> AttributedString {
        let raise = UIFontMetrics(forTextStyle: .body).scaledValue(for: AskLook.citeRaise)
        var out = AttributedString()
        for (i, piece) in pieces.enumerated() {
            switch piece {
            case .text(let text):
                out += AttributedString(text)
            case .cite(let id):
                let number = (order.firstIndex(of: id) ?? 0) + 1
                // 字元連接符（U+2060）：上標不會被拆到下一行開頭。後面接字的話空一點點（U+200A）
                let gap = i + 1 < pieces.count ? "\u{200A}" : ""
                var tag = AttributedString("\u{2060}" + AskReply.mark(number) + gap)
                tag.link = URL(string: "guaxiang-cite:///\(id)")
                tag.foregroundColor = Theme.accent
                tag.font = .caption.bold()
                tag[AttributeScopes.SwiftUIAttributes.BaselineOffsetAttribute.self] = raise
                out += tag
            }
        }
        return out
    }

    /// 旁白念的：上標換成「（依據一）」
    static func spoken(_ pieces: [AnswerPiece], order: [String]) -> String {
        pieces.reduce(into: "") { out, piece in
            switch piece {
            case .text(let text):
                out += text
            case .cite(let id):
                out += "（依據\(AskReply.spoken((order.firstIndex(of: id) ?? 0) + 1))）"
            }
        }
    }
}

/// 回答下面的一張出處小卡
private struct Cited: Identifiable {
    let number: Int
    let evidence: Evidence
    var id: String { evidence.id }
}

/// 出處小卡：第一行書名（rules.json 的 source；量出來的寫「你的量測」），第二行短短的條目。點了看原文
private struct SourceCard: View {
    let number: Int
    let evidence: Evidence
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.tight) {
                Text(AskReply.mark(number))
                    .font(.footnote.bold())
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 0) {
                    BookName(evidence.cardSource)
                    Text(evidence.cardTitle)
                        .font(.footnote)
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
            }
            .padding(.horizontal, Theme.group)
            .padding(.vertical, Theme.item)
            .frame(minHeight: Theme.touch)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous)
                    .strokeBorder(Theme.separator, lineWidth: Theme.hairline)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("依據\(AskReply.spoken(number))，\(evidence.cardSource)，\(evidence.cardTitle)")
        .accessibilityHint("看原文")
        .accessibilityAddTraits(.isButton)
    }
}

/// 出處小卡排成一行一行，放不下就換行。每張卡最寬到整行，字多就在卡裡換行（最大字級不爆版）
private struct CardFlow: Layout {
    var spacing: CGFloat

    private struct Item {
        let index: Int
        let x: CGFloat
        let size: CGSize
    }

    private struct Row {
        var items: [Item] = []
        var y: CGFloat = 0
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews: subviews) {
            for item in row.items {
                subviews[item.index].place(
                    at: CGPoint(x: bounds.minX + item.x, y: bounds.minY + row.y), proposal: ProposedViewSize(item.size))
            }
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        let limit: CGFloat? = width.isFinite ? width : nil
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: limit, height: nil))
            var x = row.items.isEmpty ? 0 : row.width + spacing
            if !row.items.isEmpty, x + size.width > width {
                rows.append(row)
                row = Row(y: row.y + row.height + spacing)
                x = 0
            }
            row.items.append(Item(index: index, x: x, size: size))
            row.width = x + size.width
            row.height = max(row.height, size.height)
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}

/// 輸入框上方的一顆小籤：膠囊、細框、白底，跟對話泡泡分得開。追問前面加轉彎箭頭
private struct SuggestionChip: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let text: String
    let follow: Bool
    let disabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.tight) {
                if follow {
                    Image(systemName: "arrow.turn.down.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.secondary)
                        .accessibilityHidden(true)
                }
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(disabled ? Theme.secondary : Theme.ink)
                    .multilineTextAlignment(.leading)
                    // 一般字級一行到底，橫著捲；最大字級直著排，在籤裡換行，不會一顆比螢幕還寬
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
            }
            .padding(.horizontal, Theme.group)
            .padding(.vertical, Theme.item)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.bubbleRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.bubbleRadius, style: .continuous)
                    .strokeBorder(Theme.separator, lineWidth: Theme.hairline)
            )
            .frame(minHeight: Theme.touch)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(disabled)
        .accessibilityLabel(follow ? "追問：\(text)" : text)
    }
}

/// 等回答的時候
private struct Flipping: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Theme.item) {
            Image(systemName: "book")
                .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                .accessibilityHidden(true)
            Text("翻書中")
        }
        .font(.subheadline)
        .foregroundStyle(Theme.secondary)
    }
}

/// 第一次送出時問一次。設定的「你的資料去了哪裡」可以撤回
private struct AskConsentSheet: View {
    @Environment(\.dismiss) private var dismiss
    let agree: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.group) {
                    PageTitle(
                        title: "要傳文字給 AI",
                        lead: "你的問題會先送到多米的伺服器，再轉給 Anthropic 的 Claude 產生回答。問之前要你同意。")
                    Card {
                        CardBlock(divider: false) {
                            Text("會傳給 Claude").font(.headline)
                            Text("你問的問題、前幾題的問答、你填的簡介（生日只換算成年紀）、這次量測結果的文字整理。伺服器轉完就丟，不存。")
                        }
                        CardBlock {
                            Text("只傳到伺服器").font(.headline)
                            Text("一個隨機編號、這支手機的驗證編號、購買紀錄。用來算你還能問幾題，不會給 Claude。")
                        }
                        CardBlock {
                            Text("不會傳").font(.headline)
                            Text("照片、相機畫面、臉部座標。")
                        }
                    }
                    Note("同意一次就好。之後可以到設定的「你的資料去了哪裡」撤回。").padding(.horizontal, Theme.tight)
                }
                .padding(.horizontal, Theme.screenMargin)
                .padding(.bottom, Theme.section)
            }
            BottomBar {
                Button("同意，送出這一題", action: agree).buttonStyle(.primary)
                Button("先不要") { dismiss() }.buttonStyle(.textOnly)
            }
        }
        .background(Theme.canvas.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}

/// 點了上標或出處小卡，看那一條
private struct EvidenceSheet: View {
    @Environment(\.dismiss) private var dismiss
    let evidence: Evidence
    /// 這則回答裡的第幾個依據（①②）
    let number: Int

    var body: some View {
        NavigationStack {
            Page {
                Text(evidence.title)
                    .font(.headline)
                    .padding(.top, Theme.item)
                ForEach(Array(evidence.readable.plain.enumerated()), id: \.offset) { _, line in
                    Text(line).lineSpacing(Theme.tight).textSelection(.enabled)
                }
                if !evidence.readable.original.isEmpty {
                    SectionTitle("古書原文")
                    ForEach(Array(evidence.readable.original.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(line.hasPrefix("古書：") ? Theme.quote : .footnote)
                            .foregroundStyle(line.hasPrefix("古書：") ? Color.primary : Theme.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
            // 「依據一」：跟回答裡的 ① 對得上，旁白也念得出來
            .navigationTitle("依據\(AskReply.spoken(number))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("關閉") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
