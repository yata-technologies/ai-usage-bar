import AppKit
import SwiftUI

private enum Service: String, CaseIterable {
    case claude, codex

    var name: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        }
    }

    func fetch() async -> ProviderUsage {
        switch self {
        case .claude: return await ClaudeProvider.fetch()
        case .codex: return await CodexProvider.fetch()
        }
    }
}

@MainActor
final class StatusController: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private static let selectionKey = "displayedServices"
    private var selected: [Service]
    private var results: [Service: ProviderUsage] = [:]
    private var generation = 0
    private var lastRefresh = Date.distantPast
    private var timer: Timer?
    private var refreshing = false

    static let interval: TimeInterval = 300

    override init() {
        let saved = UserDefaults.standard.stringArray(forKey: Self.selectionKey)
        let restored = Service.allCases.filter { saved?.contains($0.rawValue) == true }
        selected = restored.isEmpty ? Service.allCases : restored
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
        let version = generation
        let fetched = await withTaskGroup(of: (Service, ProviderUsage).self) { group in
            for service in selected {
                group.addTask { (service, await service.fetch()) }
            }
            var values: [Service: ProviderUsage] = [:]
            for await (service, value) in group { values[service] = value }
            return values
        }
        guard generation == version else { return }
        refreshing = false
        results = fetched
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

    private func updateIcon() {
        let now = Date()
        let windows = selected.map { results[$0]?.headline(at: now) }
        let summary = zip(selected, windows).map { service, window in
            guard let window else { return "\(service.name) –" }
            return "\(service.name) · \(window.label) \(Int(window.percent.rounded()))% · \(window.pace(at: now).label)"
        }.joined(separator: "\n")
        let image = Self.gauge(windows, at: now)
        image.accessibilityDescription = summary
        item.button?.image = image
        item.button?.toolTip = summary
    }

    /// 単独なら横棒、複数ならメニューと同じ順で縦棒を横に並べる。
    static func gauge(_ windows: [UsageWindow?], at now: Date) -> NSImage {
        let single = windows.count == 1
        let width: CGFloat = single ? 22 : 8
        let height: CGFloat = single ? 8 : 16
        let size = NSSize(width: CGFloat(windows.count) * (width + 3) - 3, height: height)
        return NSImage(size: size, flipped: false) { _ in
            for (index, window) in windows.enumerated() {
                let frame = NSRect(x: CGFloat(index) * (width + 3) + 0.5, y: 0.5,
                                   width: width - 1, height: height - 1)
                let outline = NSBezierPath(roundedRect: frame, xRadius: 2, yRadius: 2)
                let color = Self.color(for: window?.pace(at: now) ?? .unknown)
                color.setStroke()
                outline.stroke()
                guard let window, window.percent > 0 else { continue }
                var fill = frame
                let fraction = min(window.percent, 100) / 100
                if single { fill.size.width = max(1, frame.width * fraction) }
                else { fill.size.height = max(1, frame.height * fraction) }
                NSGraphicsContext.saveGraphicsState()
                outline.addClip()
                color.setFill()
                NSBezierPath(rect: fill).fill()
                NSGraphicsContext.restoreGraphicsState()
            }
            return true
        }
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
        for service in selected {
            guard let r = results[service] else {
                menu.addItem(note("\(service.name) · " + L("取得中…", "Loading…")))
                continue
            }
            let title = r.plan.map { L("\(service.name)（\($0)）", "\(service.name) (\($0))") } ?? service.name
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
        let choose = NSMenuItem(title: L("表示するサービス", "Displayed Services"), action: nil, keyEquivalent: "")
        let options = NSMenu()
        options.autoenablesItems = false
        for service in Service.allCases {
            let option = NSMenuItem(title: service.name, action: #selector(toggleService(_:)), keyEquivalent: "")
            option.representedObject = service.rawValue
            option.target = self
            option.state = selected.contains(service) ? .on : .off
            option.isEnabled = selected != [service]
            options.addItem(option)
        }
        choose.submenu = options
        menu.addItem(choose)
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

    @objc private func toggleService(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let service = Service(rawValue: id),
              selected != [service] else { return }
        selected = Service.allCases.filter { $0 == service ? !selected.contains($0) : selected.contains($0) }
        UserDefaults.standard.set(selected.map(\.rawValue), forKey: Self.selectionKey)
        generation += 1
        refreshing = false
        updateIcon()
        rebuildMenu()
        Task { await refresh() }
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
