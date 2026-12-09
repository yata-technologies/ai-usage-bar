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
        item.button?.title = "C – · O –"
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
        updateTitle()
        rebuildMenu()
    }

    // メニューを開いたとき、前回から1分以上たっていれば取り直す。
    nonisolated func menuWillOpen(_ menu: NSMenu) {
        Task { @MainActor in
            if Date().timeIntervalSince(lastRefresh) > 60 { await refresh() }
        }
    }

    private func updateTitle() {
        let s = NSMutableAttributedString()
        for (i, r) in results.enumerated() {
            if i > 0 { s.append(NSAttributedString(string: " · ")) }
            let text: String
            var color = NSColor.labelColor
            if let h = r.headline {
                text = "\(r.short) \(Int(h.rounded()))%"
                color = Self.color(for: h)
            } else {
                text = "\(r.short) –"
                color = .secondaryLabelColor
            }
            s.append(NSAttributedString(string: text, attributes: [
                .foregroundColor: color,
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            ]))
        }
        item.button?.attributedTitle = s
    }

    static func color(for pct: Double) -> NSColor {
        pct >= 90 ? .systemRed : pct >= 70 ? .systemOrange : .labelColor
    }

    private func rebuildMenu() {
        menu.removeAllItems()
        if results.isEmpty {
            menu.addItem(withTitle: "取得中…", action: nil, keyEquivalent: "")
        }
        for r in results {
            let title = r.plan.map { "\(r.name)（\($0)）" } ?? r.name
            let header = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            header.attributedTitle = NSAttributedString(string: title, attributes: [.font: NSFont.boldSystemFont(ofSize: 13)])
            menu.addItem(header)
            if let e = r.error {
                menu.addItem(note("⚠︎ \(e)"))
            }
            for w in r.windows.map({ normalized($0) }) {
                let row = NSMenuItem()
                let host = NSHostingView(rootView: WindowRow(window: w))
                host.frame = NSRect(x: 0, y: 0, width: 280, height: 40)
                row.view = host
                menu.addItem(row)
            }
            if r.error == nil && r.windows.isEmpty {
                menu.addItem(note("上限の情報がありません"))
            }
            if !r.source.isEmpty {
                menu.addItem(note("\(r.source) · \(shortTime(from: r.fetchedAt)) 時点"))
            }
            menu.addItem(.separator())
        }
        let reload = NSMenuItem(title: "今すぐ更新", action: #selector(reloadNow), keyEquivalent: "r")
        reload.target = self
        menu.addItem(reload)
        let quit = NSMenuItem(title: "終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    private func note(_ text: String) -> NSMenuItem {
        let i = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        i.attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        return i
    }

    @objc private func reloadNow() {
        Task { await refresh() }
    }
}

struct WindowRow: View {
    let window: UsageWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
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
                Text("\(shortTime(from: r)) にリセット（あと\(remaining(r))）")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 2)
        .opacity(window.active ? 1 : 0.5)
    }

    func remaining(_ d: Date) -> String {
        let s = max(0, Int(d.timeIntervalSinceNow))
        let days = s / 86_400, h = (s % 86_400) / 3600, m = (s % 3600) / 60
        if days > 0 { return "\(days)日\(h)時間" }
        if h > 0 { return "\(h)時間\(m)分" }
        return "\(m)分"
    }
}
