import AppKit
import SwiftUI

@MainActor
final class StatusController: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private static let selectionKey = "menuBarTarget"
    private static let legacySelectionKey = "displayedServices"
    /// メニューバーに出すアカウントの id（`claude:<組織>` / `codex`）。`claude` は「最初の Claude」。
    private var selectedID: String
    /// 取得した全アカウント。Claude（キーチェーン順）、OpenAI の順。
    private var results: [ProviderUsage] = []
    private var lastRefresh = Date.distantPast
    private var timer: Timer?
    private var refreshing = false

    static let interval: TimeInterval = 300

    override init() {
        let defaults = UserDefaults.standard
        selectedID = defaults.string(forKey: Self.selectionKey)
            ?? defaults.stringArray(forKey: Self.legacySelectionKey)?.first
            ?? "claude"
        super.init()
        menu.delegate = self
        item.menu = menu
        item.button?.imagePosition = .imageOnly
        updateIcon()
        rebuildMenu()
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
        Task { await refresh() }
    }

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        async let claude = ClaudeProvider.fetchAll()
        async let codex = CodexProvider.fetch()
        results = await claude + [codex]
        refreshing = false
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

    /// メニューバーに出すアカウント。保存した id が無くなっていれば同じサービスの最初、なければ先頭。
    private var current: ProviderUsage? {
        if let r = results.first(where: { $0.id == selectedID }) { return r }
        let service = selectedID.split(separator: ":").first.map(String.init) ?? selectedID
        return results.first { $0.id.hasPrefix(service) } ?? results.first
    }

    private func updateIcon() {
        let now = Date()
        let target = current
        let window = target?.error == nil ? target?.headline(at: now) : nil
        let pace = window?.pace(at: now) ?? .unknown
        var summary: String
        if let target {
            summary = target.title
            if let window {
                summary += " · \(window.label) \(Int(window.percent.rounded()))% · \(pace.label)"
            } else if let e = target.error {
                summary += " · \(e)"
            } else {
                summary += " –"
            }
        } else {
            summary = L("取得中…", "Loading…")
        }
        let image = Self.icon(for: target?.id ?? selectedID, color: Self.color(for: pace))
        image.accessibilityDescription = summary
        item.button?.image = image
        item.button?.toolTip = summary
    }

    /// サービスのアイコンをペースの色で塗ったもの。色を残すため template にはしない。
    static func icon(for id: String, color: NSColor) -> NSImage {
        let symbol = id.hasPrefix("codex") ? "hexagon.fill" : "sparkle"
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) ?? NSImage(size: NSSize(width: 16, height: 16))
        image.isTemplate = false
        return image
    }

    nonisolated static func color(for pace: Pace) -> NSColor {
        switch pace {
        case .comfortable: return .systemGreen
        case .tight: return .systemYellow
        case .over: return .systemRed
        case .unknown: return .systemGray
        }
    }

    private func rebuildMenu() {
        menu.removeAllItems()
        let now = Date()
        if results.isEmpty {
            menu.addItem(note(L("取得中…", "Loading…")))
            menu.addItem(.separator())
        }
        let shownID = current?.id
        for r in results {
            let mark = r.id == shownID ? " ●" : ""
            let title = r.title + mark
            let header = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            header.attributedTitle = NSAttributedString(string: title, attributes: [.font: NSFont.boldSystemFont(ofSize: 13)])
            menu.addItem(header)
            if let e = r.error {
                menu.addItem(note("⚠︎ \(e)"))
            }
            for w in r.windows.map({ normalized($0, now: now) }) {
                menu.addItem(viewItem(WindowRow(window: w, now: now)))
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
        if !results.isEmpty {
            let choose = NSMenuItem(title: L("メニューバーに出す", "Show in Menu Bar"), action: nil, keyEquivalent: "")
            let options = NSMenu()
            for r in results {
                let option = NSMenuItem(title: r.title, action: #selector(selectTarget(_:)), keyEquivalent: "")
                option.representedObject = r.id
                option.target = self
                option.state = r.id == shownID ? .on : .off
                options.addItem(option)
            }
            choose.submenu = options
            menu.addItem(choose)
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

    @objc private func selectTarget(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        selectedID = id
        UserDefaults.standard.set(id, forKey: Self.selectionKey)
        updateIcon()
        rebuildMenu()
    }

    @objc private func reloadNow() {
        Task { await refresh() }
    }
}

struct WindowRow: View {
    let window: UsageWindow
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(window.label)
                Spacer()
                Text("\(Int(window.percent.rounded()))%").monospacedDigit().bold()
            }
            .font(.system(size: 12))
            ProgressView(value: min(window.percent, 100), total: 100)
                .tint(Color(nsColor: StatusController.color(for: window.pace(at: now))))
            Text(window.pace(at: now).label)
                .font(.system(size: 10)).foregroundStyle(.secondary)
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
