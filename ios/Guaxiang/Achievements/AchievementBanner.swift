import SwiftUI
import UIKit

/// 新拿到印章時，從畫面最上面滑下一條：印章＋「拿到新印章：名稱」，幾秒後自己收，點一下也收。
/// 好幾枚一起拿到合成一條。不發通知、不蓋整頁。
/// 放在自己的一個小視窗裡：報告視窗拉到整頁、問古書開著，也蓋不住它
@MainActor
final class AchievementBannerCenter {
    static let shared = AchievementBannerCenter()

    private let state = AchievementBannerState()
    private var window: UIWindow?
    private var token: NSObjectProtocol?
    private var hideTask: Task<Void, Never>?
    /// 相書開卷在播：新拿到的先記著。那一條會蓋住返回鈕，也會跟開卷搶
    private var held: [String]?

    /// 先不要滑下來，等 release
    func hold() {
        if held == nil { held = [] }
    }

    /// 開卷播完、跳過、離開報告：記著的現在滑下來
    func release() {
        guard let ids = held else { return }
        held = nil
        if !ids.isEmpty { show(ids) }
    }

    /// App 一打開就叫一次
    func start() {
        guard token == nil else { return }
        token = NotificationCenter.default.addObserver(
            forName: Achievements.didUnlock, object: nil, queue: .main
        ) { note in
            let ids = note.userInfo?[Achievements.newIDsKey] as? [String] ?? []
            MainActor.assumeIsolated { AchievementBannerCenter.shared.show(ids) }
        }
    }

    private func show(_ ids: [String]) {
        if held != nil {
            held?.append(contentsOf: ids)
            return
        }
        let list = Achievements.list.filter { ids.contains($0.id) }
        guard !list.isEmpty, let scene = activeScene else { return }
        hideTask?.cancel()
        state.list = list
        let w = window ?? makeWindow(scene)
        let main = scene.windows.first { $0.isKeyWindow }
        let top = main?.safeAreaInsets.top ?? 0
        // 這個小視窗是後來才開的，設定裡選的淺色深色要自己跟上
        w.overrideUserInterfaceStyle = main?.overrideUserInterfaceStyle ?? .unspecified
        w.frame = CGRect(x: 0, y: 0, width: scene.coordinateSpace.bounds.width, height: top + Self.height)
        w.isHidden = false
        window = w
        withAnimation(Theme.transition) { state.shown = true }
        UIAccessibility.post(notification: .announcement, argument: AchievementText.banner(list))
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Theme.bannerSeconds))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        hideTask?.cancel()
        withAnimation(Theme.transition) { state.shown = false }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.fadeOut))
            guard let self, !self.state.shown else { return }
            self.window?.isHidden = true
        }
    }

    private var activeScene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    private func makeWindow(_ scene: UIWindowScene) -> UIWindow {
        let host = UIHostingController(rootView: AchievementBannerHost(state: state) { [weak self] in self?.hide() })
        host.view.backgroundColor = .clear
        let w = PassthroughWindow(windowScene: scene)
        w.windowLevel = .alert + 1
        w.backgroundColor = .clear
        w.rootViewController = host
        return w
    }

    /// 小視窗多高（狀態列下面）：放得下一條，字放大也夠
    private static let height: CGFloat = 140
    private static let fadeOut: Double = 0.4
}

@MainActor
private final class AchievementBannerState: ObservableObject {
    @Published var list: [Achievement] = []
    @Published var shown = false
}

/// 只有那一條接得到手指，旁邊空的地方點下去，照常點到後面的畫面
private final class PassthroughWindow: UIWindow {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event) else { return nil }
        return hit == rootViewController?.view ? nil : hit
    }
}

private struct AchievementBannerHost: View {
    @ObservedObject var state: AchievementBannerState
    let onTap: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack {
            if state.shown, !state.list.isEmpty {
                AchievementBanner(list: state.list, onTap: onTap)
                    .padding(.horizontal, Theme.screenMargin)
                    .padding(.top, Theme.item)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 那一條：印章、「拿到新印章：名稱」、條件
struct AchievementBanner: View {
    let list: [Achievement]
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: Theme.group) {
                if let first = list.first {
                    AchievementSeal(achievement: first, got: true, size: Theme.badgeBanner)
                }
                VStack(alignment: .leading, spacing: Theme.tight / 2) {
                    Text(AchievementText.banner(list)).font(.headline).foregroundStyle(Theme.ink)
                    Text(hint).font(.footnote).foregroundStyle(Theme.secondary)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.cardPad)
            .padding(.vertical, Theme.group)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous)
                    .strokeBorder(Theme.separator, lineWidth: Theme.hairline)
            }
            .shadow(color: .black.opacity(Theme.bannerShadow), radius: Theme.group, y: Theme.tight)
            .contentShape(RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(AchievementText.banner(list))
        .accessibilityHint("收起來。拿到的印章在設定最上面")
    }

    private var hint: String {
        list.count == 1 ? (list.first?.how ?? "") : "拿到的印章在設定最上面"
    }
}
