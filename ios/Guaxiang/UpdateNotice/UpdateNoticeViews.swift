import Accessibility
import SwiftUI

extension View {
    /// 掛在 app 最外層的畫面：出現後查一次 App Store，有新版本時從下面滑上來一張卡片；更新後顯示新功能。
    /// bottomInset 是卡片離底部安全區的距離（有浮動分頁列就讓到它上面）；
    /// isHidden 給「底部是輸入列」這種頁面用，先不畫卡片，離開那頁再出現
    func updateNotice(
        _ notice: UpdateNotice,
        style: UpdateNoticeStyle,
        bottomInset: CGFloat,
        isHidden: Bool = false
    ) -> some View {
        modifier(UpdateNoticeModifier(notice: notice, style: style, bottomInset: bottomInset, isHidden: isHidden))
    }
}

private struct UpdateNoticeModifier: ViewModifier {
    @Bindable var notice: UpdateNotice
    let style: UpdateNoticeStyle
    let bottomInset: CGFloat
    let isHidden: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay {
                ZStack(alignment: .bottom) {
                    if let release = notice.newVersion, !isHidden {
                        UpdateNoticeCard(release: release, appName: notice.config.appName, style: style) {
                            notice.dismissNewVersion()
                        }
                        .padding(.horizontal, UpdateNoticeMetric.gapXL)
                        .padding(.bottom, bottomInset)
                        .transition(transition)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                // 鍵盤叫出來時留在原位，不跟著被推到鍵盤上面
                .ignoresSafeArea(.keyboard, edges: .bottom)
                .animation(reduceMotion ? nil : UpdateNoticeMetric.motion, value: notice.newVersion)
            }
            .sheet(item: $notice.whatsNew) { release in
                WhatsNewSheet(release: release, appName: notice.config.appName, style: style) {
                    notice.dismissWhatsNew()
                }
            }
            .onAppear {
                // 另外開一個工作：掛在會被推走的那一頁時，頁面一離開，用 .task 會把查到一半的取消掉，
                // 那天就白查了。一天只查一次由 checkAppStore 自己管，重複叫沒關係
                Task {
                    await notice.checkAppStore()
                }
            }
    }

    /// 減少動態開著：直接出現，不滑
    private var transition: AnyTransition {
        reduceMotion ? AnyTransition.identity : AnyTransition.move(edge: .bottom).combined(with: .opacity)
    }
}

/// 「有新版本」的卡片。浮在畫面上，不擋後面的操作
private struct UpdateNoticeCard: View {
    let release: AppStoreRelease
    let appName: String
    let style: UpdateNoticeStyle
    let onDismiss: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        // 字級開到最大、卡片比畫面高時才改成可以捲
        ViewThatFits(in: .vertical) {
            card
            ScrollView {
                card
            }
        }
        .background(style.surface, in: shape)
        .clipShape(shape)
        // 深色時看不到陰影，後面又是同色的卡片：描一圈淡線才看得出邊
        .overlay {
            shape.strokeBorder(style.separator, lineWidth: 1).allowsHitTesting(false)
        }
        .shadow(color: style.shadowColor, radius: style.shadowRadius, y: style.shadowY)
        .onAppear {
            AccessibilityNotification.Announcement(UpdateNoticeText.title + "，" + message).post()
        }
    }

    private var message: String {
        UpdateNoticeText.body(appName: appName, version: release.version)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: style.cardRadius)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: UpdateNoticeMetric.gapL) {
            VStack(alignment: .leading, spacing: UpdateNoticeMetric.gapXS) {
                Text(UpdateNoticeText.title)
                    .font(style.headlineFont)
                    .foregroundStyle(style.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .font(style.bodyFont)
                    .foregroundStyle(style.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            // 讓出右上角的關閉鈕
            .padding(.trailing, UpdateNoticeMetric.touch - UpdateNoticeMetric.gapM)
            buttons
        }
        .padding(UpdateNoticeMetric.gapXL)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .topTrailing) {
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: UpdateNoticeMetric.gapL, weight: .semibold))
                    .foregroundStyle(style.textSecondary)
                    .frame(width: UpdateNoticeMetric.touch, height: UpdateNoticeMetric.touch)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(UpdateNoticeText.close)
            .padding(UpdateNoticeMetric.gapS)
        }
    }

    /// 並排放得下就並排，放不下（小手機、大字級）上下疊
    private var buttons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: UpdateNoticeMetric.gapM) {
                later
                    .fixedSize(horizontal: true, vertical: false)
                openStore
            }
            VStack(spacing: UpdateNoticeMetric.gapM) {
                openStore
                later
            }
        }
    }

    private var later: some View {
        style.secondaryButton(UpdateNoticeText.later, onDismiss)
    }

    private var openStore: some View {
        style.primaryButton(UpdateNoticeText.openStore) {
            openURL(release.pageURL)
            onDismiss()
        }
    }
}

/// 更新後第一次打開的「新功能」頁
private struct WhatsNewSheet: View {
    let release: WhatsNewRelease
    let appName: String
    let style: UpdateNoticeStyle
    let onDone: () -> Void

    var body: some View {
        // 內容比半頁高時（字放大、幾點都長）標題會被頂到拉桿後面：內容放進捲動區、從上往下排，按鈕固定在底下
        VStack(spacing: UpdateNoticeMetric.gapL) {
            ScrollView {
                VStack(alignment: .leading, spacing: UpdateNoticeMetric.gapXL) {
                    Text(UpdateNoticeText.whatsNewTitle(appName: appName, version: release.version))
                        .font(style.titleFont)
                        .foregroundStyle(style.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    WhatsNewPoints(points: release.points, style: style)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, UpdateNoticeMetric.sheetTop)
            }
            .scrollBounceBehavior(.basedOnSize)
            style.primaryButton(UpdateNoticeText.done, onDone)
        }
        .padding(.horizontal, UpdateNoticeMetric.gapXXL)
        .padding(.bottom, UpdateNoticeMetric.gapXXL)
        .background(style.canvas)
        .presentationDetents([.fraction(0.7), .large])
        .presentationDragIndicator(.visible)
    }
}

/// 一版的幾點：圖示＋一句話。app 自己的「歷次新功能」頁也可以用
struct WhatsNewPoints: View {
    let points: [WhatsNewRelease.Point]
    let style: UpdateNoticeStyle
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = UpdateNoticeMetric.icon

    var body: some View {
        VStack(alignment: .leading, spacing: UpdateNoticeMetric.gapL) {
            ForEach(points) { point in
                HStack(alignment: .top, spacing: UpdateNoticeMetric.gapM) {
                    Image(systemName: point.icon)
                        .symbolRenderingMode(.monochrome)
                        .font(.body)
                        .foregroundStyle(style.accent)
                        .frame(width: iconWidth)
                        .accessibilityHidden(true)
                    Text(point.text)
                        .font(style.bodyFont)
                        .foregroundStyle(style.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// 設定頁的「產品更新」開關。關掉就完全不查；更新後的新功能頁不受影響
struct UpdateNoticeToggleRow: View {
    private let notice: UpdateNotice
    private let style: UpdateNoticeStyle
    @AppStorage private var isOn: Bool
    /// 圖示欄跟著字級變寬，跟 VeggieKit 的設定列對齊
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = UpdateNoticeMetric.icon

    init(notice: UpdateNotice, style: UpdateNoticeStyle) {
        self.notice = notice
        self.style = style
        _isOn = AppStorage(wrappedValue: true, notice.enabledKey)
    }

    var body: some View {
        HStack(spacing: UpdateNoticeMetric.gapM) {
            Image(systemName: "bell.badge")
                .symbolRenderingMode(.monochrome)
                .font(.body)
                .foregroundStyle(style.accent)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            Toggle(UpdateNoticeText.settingsTitle, isOn: $isOn)
                .font(style.bodyFont)
                .foregroundStyle(style.textPrimary)
                .tint(style.accent)
        }
        .frame(minHeight: style.rowHeight)
        .onChange(of: isOn) {
            if !isOn {
                notice.dismissNewVersion()
            }
        }
    }
}

/// 設定頁的測試開關，三列按鈕。外面先問 UpdateNotice.showsTestTools，正式版不要放
struct UpdateNoticeTestRows: View {
    let notice: UpdateNotice
    let style: UpdateNoticeStyle
    /// 兩個「模擬」怎麼跑。設定頁蓋在掛 .updateNotice 的那一頁上面時，由 app 先把設定頁收掉再跑，不然看不到
    var simulate: (@escaping () -> Void) -> Void = { $0() }
    /// 清除紀錄之後跳一下提示
    let onCleared: () -> Void
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = UpdateNoticeMetric.icon

    var body: some View {
        row("bell.badge", UpdateNoticeText.testNewVersion) {
            simulate { notice.simulateNewVersion() }
        }
        divider
        row("gift", UpdateNoticeText.testJustUpdated) {
            simulate { notice.simulateJustUpdated() }
        }
        divider
        row("arrow.counterclockwise", UpdateNoticeText.testClear) {
            notice.clearRecords()
            onCleared()
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(style.separator)
            .frame(height: 1)
    }

    private func row(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: UpdateNoticeMetric.gapM) {
                Image(systemName: icon)
                    .symbolRenderingMode(.monochrome)
                    .font(.body)
                    .foregroundStyle(style.accent)
                    .frame(width: iconWidth)
                    .accessibilityHidden(true)
                Text(title)
                    .font(style.bodyFont)
                    .foregroundStyle(style.textPrimary)
                Spacer(minLength: 0)
            }
            .frame(minHeight: style.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
