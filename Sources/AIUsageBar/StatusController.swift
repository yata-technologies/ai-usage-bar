import AppKit
import SwiftUI

@MainActor
final class StatusController: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private var results: [ProviderUsage] = []
    private var lastRefresh = Date.distantPast
    private var timer: Timer?
    private var refreshing = false

    static let interval: TimeInterval = 300

    override init() {
        super.init()
        menu.delegate = self
        item.menu = menu
        item.button?.imagePosition = .imageOnly
        item.button?.image = Self.gauge([nil, nil])
        rebuildMenu()
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
        Task { await refresh() }
    }

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        async let c = ClaudeProvider.fetch()
        async let o = CodexProvider.fetch()
        results = await [c, o]
        lastRefresh = Date()
        updateIcon()
        rebuildMenu()
    }

    // メニューを開いたとき、前回から1分以上たっていれば取り直す。
    nonisolated func menuWillOpen(_ menu: NSMenu) {
        Task { @MainActor in
            if Date().timeIntervalSince(lastRefresh) > 60 { await refresh() }
        }
    }

    /// メニューバーは幅を取らないよう、数字ではなく小さなゲージだけを出す。
    /// 上が Claude、下が OpenAI。数値はツールチップとメニューで見る。
    private func updateIcon() {
        item.button?.image = Self.gauge(results.map(\.headline))
        item.button?.toolTip = results.map { r in
            "\(r.name) " + (r.headline.map { "\(Int($0.rounded()))%" } ?? "–")
        }.joined(separator: "\n")
    }

    /// サービスごとに横棒を1本ずつ縦に積んだアイコン。取れていないサービスは枠だけ薄く出す。
    /// 描画は表示のたびに走るので、labelColor はメニューバーの明暗に合わせて解決される。
    static func gauge(_ values: [Double?]) -> NSImage {
        let w: CGFloat = 22, barH: CGFloat = 6, gap: CGFloat = 2
        let n = max(values.count, 1)
        let h = CGFloat(n) * barH + CGFloat(n - 1) * gap
        let img = NSImage(size: NSSize(width: w, height: h), flipped: true) { _ in
            for (i, v) in values.enumerated() {
                let y = CGFloat(i) * (barH + gap)
                let frame = NSRect(x: 0.5, y: y + 0.5, width: w - 1, height: barH - 1)
                let outline = NSBezierPath(roundedRect: frame, xRadius: 2, yRadius: 2)
                outline.lineWidth = 1
                NSColor.labelColor.withAlphaComponent(v == nil ? 0.3 : 0.7).setStroke()
                outline.stroke()
                guard let v, v > 0 else { continue }
                let fill = NSRect(x: 0.5, y: y + 0.5,
                                  width: max(2, (w - 1) * min(v, 100) / 100), height: barH - 1)
                color(for: v).setFill()
                NSBezierPath(roundedRect: fill, xRadius: 2, yRadius: 2).fill()
            }
            return true
        }
        img.accessibilityDescription = "AI usage"
        return img
    }

    nonisolated static func color(for pct: Double) -> NSColor {
        pct >= 90 ? .systemRed : pct >= 70 ? .systemOrange : .labelColor
    }

    private func rebuildMenu() {
        menu.removeAllItems()
        if results.isEmpty {
            menu.addItem(withTitle: L("取得中…", "Loading…"), action: nil, keyEquivalent: "")
        }
        for r in results {
            let title = r.plan.map { L("\(r.name)（\($0)）", "\(r.name) (\($0))") } ?? r.name
            let header = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            header.attributedTitle = NSAttributedString(string: title, attributes: [.font: NSFont.boldSystemFont(ofSize: 13)])
            menu.addItem(header)
            if let e = r.error {
                menu.addItem(note("⚠︎ \(e)"))
            }
            for w in r.windows.map({ normalized($0) }) {
                menu.addItem(viewItem(WindowRow(window: w)))
            }
            if r.error == nil && r.windows.isEmpty {
                menu.addItem(note(L("上限の情報がありません", "No limit information")))
            }
            if !r.source.isEmpty {
                let at = shortTime(from: r.fetchedAt)
                let n = note(L("\(at) 時点", "As of \(at)"))
                n.toolTip = r.source
                menu.addItem(n)
            }
            menu.addItem(.separator())
        }
        let reload = NSMenuItem(title: L("今すぐ更新", "Refresh Now"), action: #selector(reloadNow), keyEquivalent: "r")
        reload.target = self
        menu.addItem(reload)
        let quit = NSMenuItem(title: L("終了", "Quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    /// 補足の行。長い文（エラーなど）はメニューを広げず、幅に収まるよう折り返す。
    private func note(_ text: String) -> NSMenuItem {
        viewItem(NoteRow(text: text))
    }

    /// SwiftUI の行を、メニューの幅（menuWidth）に合わせた高さで載せる。
    private func viewItem(_ view: some View) -> NSMenuItem {
        let host = NSHostingView(rootView: view.frame(width: Self.menuWidth, alignment: .leading))
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let i = NSMenuItem()
        i.view = host
        return i
    }

    /// メニューの幅。行はこの幅で描き、収まらない文は折り返す。
    nonisolated static let menuWidth: CGFloat = 200
    nonisolated static let rowPadding: CGFloat = 14

    @objc private func reloadNow() {
        Task { await refresh() }
    }
}

struct WindowRow: View {
    let window: UsageWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(window.label)
                Spacer()
                Text("\(Int(window.percent.rounded()))%").monospacedDigit().bold()
            }
            .font(.system(size: 12))
            ProgressView(value: min(window.percent, 100), total: 100)
                .tint(Color(nsColor: StatusController.color(for: window.percent) == .labelColor
                    ? .controlAccentColor : StatusController.color(for: window.percent)))
            if let r = window.resetsAt {
                Text("↻ \(shortTime(from: r)) · " + L("あと\(remaining(r))", "in \(remaining(r))"))
                    .font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, StatusController.rowPadding)
        .padding(.vertical, 2)
        .opacity(window.active ? 1 : 0.5)
    }

    func remaining(_ d: Date) -> String {
        let s = max(0, Int(d.timeIntervalSinceNow))
        let days = s / 86_400, h = (s % 86_400) / 3600, m = (s % 3600) / 60
        if days > 0 { return L("\(days)日\(h)時間", "\(days)d \(h)h") }
        if h > 0 { return L("\(h)時間\(m)分", "\(h)h \(m)m") }
        return L("\(m)分", "\(m)m")
    }
}

struct NoteRow: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, StatusController.rowPadding)
            .padding(.vertical, 1)
    }
}
