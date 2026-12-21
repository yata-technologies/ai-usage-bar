import AppKit
import SwiftUI

@MainActor
final class StatusController: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private static let selectionKey = "menuBarTargets"
    private static let legacySelectionKeys = ["menuBarTarget", "displayedServices"]
    /// メニューバーに並べられる最大数。それより多いと見づらくなる。
    static let maxShown = 3
    /// メニューバーに出すアカウントの id（`claude:<組織>` / `codex`）。nil なら先頭から maxShown 件。
    /// `claude` / `codex` だけの id は旧設定の名残で、そのサービスの最初のアカウントを指す。
    private var selectedIDs: [String]?
    private var results: [ProviderUsage] = []
    private var lastRefresh = Date.distantPast
    private var timer: Timer?
    private var refreshing = false

    static let interval: TimeInterval = 300

    override init() {
        let defaults = UserDefaults.standard
        selectedIDs = defaults.stringArray(forKey: Self.selectionKey)
            ?? defaults.string(forKey: Self.legacySelectionKeys[0]).map { [$0] }
            ?? defaults.stringArray(forKey: Self.legacySelectionKeys[1])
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

    /// メニューバーに出すアカウント（メニューと同じ順、最大 maxShown 件）。
    private var shown: [ProviderUsage] {
        guard let ids = selectedIDs else { return Array(results.prefix(Self.maxShown)) }
        // id が無くなっていれば読み飛ばす。`claude` のような旧い id はそのサービスの最初のアカウント。
        let matched = Set(ids.compactMap { id in
            results.first { $0.id == id }?.id
                ?? (id.contains(":") ? nil : results.first { $0.id.hasPrefix(id) }?.id)
        })
        let picked = results.filter { matched.contains($0.id) }
        return picked.isEmpty ? Array(results.prefix(1)) : Array(picked.prefix(Self.maxShown))
    }

    private func updateIcon() {
        let now = Date()
        let items = shown
        let summary = items.isEmpty ? L("取得中…", "Loading…") : items.map { Self.summary($0, at: now) }.joined(separator: "\n")
        let image = Self.tanks(items, at: now)
        image.accessibilityDescription = summary
        item.button?.image = image
        item.button?.toolTip = summary
    }

    static func summary(_ r: ProviderUsage, at now: Date) -> String {
        if let e = r.error { return "\(r.badge) \(r.title) · \(e)" }
        guard let w = r.headline(at: now) else { return "\(r.badge) \(r.title) –" }
        var s = "\(r.badge) \(r.title) · \(w.label) \(Int(w.percent.rounded()))%"
        if let ratio = w.budgetRatio(at: now) { s += " · " + L("目安の\(Int((ratio * 100).rounded()))%", "\(Int((ratio * 100).rounded()))% of pace") }
        return s + " · \(w.pace(at: now).label)"
    }

    /// アカウントごとに「頭文字 + 縦のタンク」を左から並べる。
    /// タンクの水位は今の時点での相対的な空き（目安に対してまだ使える割合）、色は安全・注意・危険。
    /// 文字やタンクの色を残すため template にはしない。
    static func tanks(_ items: [ProviderUsage], at now: Date) -> NSImage {
        let height: CGFloat = 16, tankWidth: CGFloat = 6, letterWidth: CGFloat = 8, gap: CGFloat = 5
        let unit = letterWidth + tankWidth
        let count = max(items.count, 1)
        let size = NSSize(width: CGFloat(count) * (unit + gap) - gap, height: height)
        let image = NSImage(size: size, flipped: false) { _ in
            let font = NSFont.systemFont(ofSize: 10, weight: .semibold)
            for i in 0..<count {
                let r = i < items.count ? items[i] : nil
                let x = CGFloat(i) * (unit + gap)
                let window = r?.error == nil ? r?.headline(at: now) : nil
                let color = Self.color(for: window?.pace(at: now) ?? .unknown)
                let letter = NSAttributedString(string: r?.badge ?? "–", attributes: [.font: font, .foregroundColor: NSColor.labelColor])
                let ls = letter.size()
                letter.draw(at: NSPoint(x: x + (letterWidth - ls.width) / 2 - 0.5, y: (height - ls.height) / 2))
                let frame = NSRect(x: x + letterWidth + 0.5, y: 0.5, width: tankWidth - 1, height: height - 1)
                let outline = NSBezierPath(roundedRect: frame, xRadius: 1.5, yRadius: 1.5)
                color.setStroke()
                outline.lineWidth = 1
                outline.stroke()
                guard let window else { continue }
                let room = window.room(at: now)
                guard room > 0 else { continue }
                var fill = frame
                fill.size.height = max(1, frame.height * room)
                NSGraphicsContext.saveGraphicsState()
                outline.addClip()
                color.setFill()
                NSBezierPath(rect: fill).fill()
                NSGraphicsContext.restoreGraphicsState()
            }
            return true
        }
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
        let shownIDs = shown.map(\.id)
        for r in results {
            let title = shownIDs.contains(r.id) ? "\(r.badge) · \(r.title)" : r.title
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
            options.autoenablesItems = false
            options.addItem(note(L("最大\(Self.maxShown)件まで", "Up to \(Self.maxShown)")))
            for r in results {
                let option = NSMenuItem(title: "\(r.badge) · \(r.title)", action: #selector(toggleTarget(_:)), keyEquivalent: "")
                option.representedObject = r.id
                option.target = self
                let on = shownIDs.contains(r.id)
                option.state = on ? .on : .off
                // 最後の1件は外せない。上限に達したら残りは選べない。
                option.isEnabled = on ? shownIDs.count > 1 : shownIDs.count < Self.maxShown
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

    @objc private func toggleTarget(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        var ids = shown.map(\.id)
        if let i = ids.firstIndex(of: id) {
            guard ids.count > 1 else { return }
            ids.remove(at: i)
        } else {
            guard ids.count < Self.maxShown else { return }
            ids.append(id)
        }
        // メニューと同じ順に揃える。
        ids = results.map(\.id).filter(ids.contains)
        selectedIDs = ids
        UserDefaults.standard.set(ids, forKey: Self.selectionKey)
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
            Text(paceText)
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

    /// 「余裕あり · 目安の45%」。目安は、枠の経過割合ぶん使った場合の量。
    var paceText: String {
        let label = window.pace(at: now).label
        guard let ratio = window.budgetRatio(at: now) else { return label }
        let pct = Int((ratio * 100).rounded())
        return label + " · " + L("目安の\(pct)%", "\(pct)% of pace")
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
