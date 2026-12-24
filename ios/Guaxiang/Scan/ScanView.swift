import SwiftUI
import UIKit
import VeggieKit

/// 掃臉：深色底、相機畫面、橢圓框外圈是進度、一次只講一件事
struct ScanView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var session = FaceScanSession()
    @State private var showTip = false
    /// 收滿蓋印：只蓋一次、只前進一次（ScanSealGate）
    @State private var gate = ScanSealGate()
    /// 印壓到底了沒
    @State private var stamped = false
    @State private var stampTask: Task<Void, Never>?
    /// 下一頁要用的東西，蓋印的時候在背景先算
    @State private var marks: MarkSetup?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    /// 畫面是「收好了」的樣子。往下走、按取消之後這一頁還在滑出去，也維持這個樣子，字不跳回掃描的提醒
    private var finishedLook: Bool { gate.sealed || stamped }
    private var progress: Double { min(1, Double(session.count) / Double(ScanGate.needFrames)) }
    private var percent: Int { Int((progress * 100).rounded(.down)) }

    var body: some View {
        Group {
            if let blocked = session.blocked {
                ScanBlockedView(blocked: blocked)
            } else {
                scanner
            }
        }
        .navigationBarBackButtonHidden(session.blocked == nil)
        .toolbar(session.blocked == nil ? .hidden : .visible, for: .navigationBar)
        .onAppear {
            session.start()
            gate = ScanSealGate()
            stamped = false
            marks = nil
        }
        .onDisappear {
            leave()
            session.stop()
        }
        .onReceive(session.$finished) { capture in
            if let capture { stamp(capture) }
        }
        // 蓋印途中切到背景、來電、相機出錯：印留著，不自動換頁，回來點一下才走
        .onChange(of: scenePhase) { _, phase in if phase != .active { holdStamp() } }
        .onChange(of: session.failure) { _, failure in if failure != nil { holdStamp() } }
        .onChange(of: session.blocked) { _, blocked in if blocked != nil { leave() } }
    }

    // MARK: 收滿蓋印

    private func stamp(_ capture: ScanCapture) {
        guard gate.stamp(active: scenePhase == .active) else { return }
        prepareMarks(capture.best)
        UIAccessibility.post(notification: .announcement, argument: ScanText.done)
        guard gate.phase == .sealing else {
            stamped = true
            return
        }
        stampTask = Task { @MainActor in await playStamp() }
    }

    /// 壓下來 → 到底那一刻震一下（整個收滿只有這一次）→ 停一下 → 下一頁
    private func playStamp() async {
        let haptic = UINotificationFeedbackGenerator()
        haptic.prepare()
        if reduceMotion {
            stamped = true
        } else {
            withAnimation(.easeIn(duration: Theme.stampDrop)) { stamped = true }
            guard await Beat.rest(Theme.stampDrop) else { return }
        }
        if VeggieHaptics.isEnabled { haptic.notificationOccurred(.success) }
        let hold = UIAccessibility.isVoiceOverRunning ? Theme.stampHoldSpoken : Theme.stampHold
        guard await Beat.rest(hold + Beat.linger) else { return }
        advance(byTap: false)
    }

    private func advance(byTap: Bool) {
        guard let capture = session.finished, gate.advance(byTap: byTap) else { return }
        stampTask?.cancel()
        model.scanFinished(capture, marks: marks)
    }

    private func holdStamp() {
        guard gate.hold() else { return }
        stampTask?.cancel()
        stamped = true
    }

    /// 取消、離開這一頁：之後什麼都不會推
    private func leave() {
        stampTask?.cancel()
        gate.close()
    }

    private func prepareMarks(_ best: BestShot) {
        Task { @MainActor in
            marks = await Task.detached(priority: .userInitiated) { MarkSetup(best) }.value
        }
    }

    /// 蓋印時整個畫面點哪裡都往下走（取消除外）
    private var tapLayer: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture { advance(byTap: true) }
    }

    // MARK: 畫面

    private var scanner: some View {
        VStack(spacing: Theme.group) {
            topRow
            scanBody
                .overlay {
                    if gate.sealed {
                        tapLayer
                            .accessibilityElement()
                            .accessibilityLabel(ScanText.next)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { advance(byTap: true) }
                            // 等人點的時候旁白才需要這顆；會自己往下走的時候不多念
                            .accessibilityHidden(gate.phase != .held)
                    }
                }
        }
        // 兩塊中間的縫、取消那一列空的地方、螢幕邊邊也點得到
        .background {
            if gate.sealed { tapLayer.ignoresSafeArea().accessibilityHidden(true) }
        }
        .background(ScanColor.background.ignoresSafeArea())
        .task {
            // 一分鐘還沒掃完，給一張提示卡
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            showTip = true
        }
    }

    private var topRow: some View {
        HStack {
            Button("取消") {
                leave()
                session.stop()
                model.cancelScan()
            }
            .frame(minWidth: Theme.touch, minHeight: Theme.touch)
            Spacer()
            Text("只留一張照片在手機裡，不會傳出去").font(.footnote).allowsHitTesting(false)
        }
        .foregroundStyle(ScanColor.text)
        .padding(.horizontal, Theme.screenMargin)
    }

    private var scanBody: some View {
        VStack(spacing: Theme.group) {
            ZStack {
                CameraPreview(session: session)
                    .clipShape(Ellipse())
                    .padding(Theme.group)
                Ellipse()
                    .stroke(ScanColor.track, lineWidth: 6)
                    .padding(Theme.group)
                ScanRing()
                    .trim(from: 0, to: progress)
                    .stroke(
                        session.isGood ? ScanColor.good : ScanColor.ring,
                        style: StrokeStyle(lineWidth: 6, lineCap: .round)
                    )
                    .padding(Theme.group)
                    .animation(reduceMotion ? nil : Theme.change, value: session.count)
                // 一直都在、平常透明：印才有「從大壓下來」的動畫。顏色固定用淺色那組朱紅，跟這一頁一樣不分深淺色
                // 字放很大時框會變小，印跟著縮，不然會蓋到下面的「100%」
                GeometryReader { box in
                    Seal(text: "相", size: min(Theme.stampSize, box.size.width * Theme.stampShare))
                        .dynamicTypeSize(.large)
                        .environment(\.colorScheme, .light)
                        .rotationEffect(.degrees(Theme.badgeTilt))
                        .scaleEffect(stamped ? 1 : Theme.stampFrom)
                        .opacity(stamped ? 1 : 0)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .padding(.horizontal, Theme.section)
            .overlay(alignment: .bottom) {
                Text("\(percent)%")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .contentTransition(.numericText(value: Double(percent)))
                    .foregroundStyle(ScanColor.text)
                    .padding(.horizontal, Theme.cardPad)
                    .padding(.vertical, Theme.tight)
                    .background(ScanColor.chip)
                    .clipShape(Capsule())
            }
            .accessibilityElement()
            .accessibilityLabel("掃描百分之 \(percent)")

            Text(finishedLook ? ScanText.done : session.failure ?? session.hint)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
                .foregroundStyle(ScanColor.text)
                .padding(.horizontal, Theme.screenMargin)
                .padding(.top, Theme.section)
                .accessibilityAddTraits(.updatesFrequently)
            // 蓋印時只講「收好了」，掃描的提醒都先藏起來（位置留著，畫面不跳）
            Text(gate.phase == .held ? ScanText.next : "照上面說的做，對了就會自己繼續掃。")
                .font(.subheadline)
                .foregroundStyle(ScanColor.secondary)
                .opacity(finishedLook && gate.phase != .held ? 0 : 1)
                .accessibilityHidden(finishedLook)

            Spacer(minLength: 0)
            if showTip {
                Text("卡住了嗎？看看這幾件事：眼鏡拿下來了嗎？臉有對著窗戶嗎？手機要跟眼睛一樣高，離臉大約一個半手掌遠。臉放輕鬆，不用笑。")
                    .font(.footnote)
                    .foregroundStyle(ScanColor.text)
                    .padding(Theme.cardPad)
                    .background(ScanColor.chip)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous))
                    .padding(.horizontal, Theme.screenMargin)
                    .opacity(finishedLook ? 0 : 1)
                    .accessibilityHidden(finishedLook)
            }
            #if DEVTOOLS
                Text(session.debugLine).font(.caption2).foregroundStyle(ScanColor.secondary)
            #endif
            Text("掃到 100% 就好。中間離開 app 的話，回來要從頭掃。")
                .font(.footnote)
                .foregroundStyle(ScanColor.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Theme.screenMargin)
                .padding(.bottom, Theme.item)
                .opacity(finishedLook ? 0 : 1)
                .accessibilityHidden(finishedLook)
        }
    }
}

/// 進度圈：貼著橢圓框，從正上方順時針畫。
/// 不能拿 Ellipse 轉 90 度，直的橢圓會變成橫的，超出螢幕
struct ScanRing: Shape {
    func path(in rect: CGRect) -> Path {
        var circle = Path()
        circle.addArc(center: .zero, radius: 0.5, startAngle: .degrees(-90), endAngle: .degrees(270), clockwise: false)
        return circle.applying(
            CGAffineTransform(translationX: rect.midX, y: rect.midY).scaledBy(x: rect.width, y: rect.height))
    }
}

private enum ScanText {
    static let done = "掃好了"
    static let next = "點一下繼續"
}

/// 掃描畫面固定用深色，淺色深色模式都一樣，讓相機畫面最亮
private enum ScanColor {
    static let background = Color(red: 0x1A / 255, green: 0x17 / 255, blue: 0x14 / 255)
    static let chip = Color(red: 0x2C / 255, green: 0x27 / 255, blue: 0x24 / 255)
    static let track = Color(red: 0x3A / 255, green: 0x35 / 255, blue: 0x30 / 255)
    static let ring = Color(red: 0xE8 / 255, green: 0x82 / 255, blue: 0x6F / 255)
    static let good = Color(red: 0x9D / 255, green: 0xC2 / 255, blue: 0xA5 / 255)
    static let text = Color(red: 0xF5 / 255, green: 0xF5 / 255, blue: 0xF7 / 255)
    static let secondary = Color(red: 0xA1 / 255, green: 0xA1 / 255, blue: 0xA8 / 255)
}

/// 掃不了：相機被拒、手機沒有原深感相機。整頁說明，給下一步（準則 3-32、10-7）
struct ScanBlockedView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openURL) private var openURL
    let blocked: FaceScanSession.Blocked

    var body: some View {
        VStack(spacing: Theme.section) {
            Spacer(minLength: 0)
            ContentUnavailableView {
                Label(
                    blocked == .denied ? "相機沒有打開，這次不能掃" : "這支手機不能掃臉",
                    systemImage: blocked == .denied ? "video.slash" : "faceid")
            } description: {
                Text(
                    blocked == .denied
                        ? "瓜相用前面的鏡頭量你的臉。拍到的畫面只留在手機裡，不會傳出去。到設定把相機打開，就能掃了。"
                        : "瓜相要用 Face ID 的那顆相機量臉。這支手機沒有，所以還不能掃。")
            }
            VStack(spacing: Theme.item) {
                if blocked == .denied {
                    Button("去設定打開") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .buttonStyle(.primary)
                }
                Button("先看一份範例報告") { model.openSample() }
                    .buttonStyle(PrimaryButtonStyle(kind: blocked == .denied ? .text : .primary))
            }
            .padding(.horizontal, Theme.screenMargin)
            Spacer(minLength: 0)
        }
        .background(Theme.canvas.ignoresSafeArea())
    }
}
