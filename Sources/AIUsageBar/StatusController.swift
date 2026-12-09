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
                let row = NSMenuItem()
                let host = NSHostingView(rootView: WindowRow(window: w))
                host.frame = NSRect(x: 0, y: 0, width: 280, height: 40)
                row.view = host
                menu.addItem(row)
            }
            if r.error == nil && r.windows.isEmpty {
                menu.addItem(note(L("上限の情報がありません", "No limit information")))
            }
            if !r.source.isEmpty {
                let at = shortTime(from: r.fetchedAt)
                menu.addItem(note(L("\(r.source) · \(at) 時点", "\(r.source) · as of \(at)")))
            }
            menu.addItem(.separator())
        }
        let reload = NSMenuItem(title: L("今すぐ更新", "Refresh Now"), action: #selector(reloadNow), keyEquivalent: "r")
        reload.target = self
        menu.addItem(reload)
        let quit = NSMenuItem(title: L("終了", "Quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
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
                Text(L("\(shortTime(from: r)) にリセット（あと\(remaining(r))）",
                       "Resets \(shortTime(from: r)) (in \(remaining(r)))"))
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
        if days > 0 { return L("\(days)日\(h)時間", "\(days)d \(h)h") }
        if h > 0 { return L("\(h)時間\(m)分", "\(h)h \(m)m") }
        return L("\(m)分", "\(m)m")
    }
}
