import AppKit

let args = CommandLine.arguments.dropFirst()

if args.contains("--version") {
    print(appVersion)
    exit(0)
}

// --print: 取得結果を端末に出して終わる（動作確認用）。
if args.contains("--print") {
    let sema = DispatchSemaphore(value: 0)
    Task {
        async let c = ClaudeProvider.fetchAll()
        async let o = CodexProvider.fetch()
        let now = Date()
        for r in await c + [o] {
            let pace = r.headline(at: now)?.pace(at: now).label ?? "-"
            print("\(r.name) plan=\(r.plan ?? "-") source=\(r.source) pace=\(pace)")
            if let e = r.error { print("  error: \(e)") }
            for w in r.windows.map({ normalized($0) }) {
                let reset = w.resetsAt.map { shortTime(from: $0) } ?? "-"
                print(String(format: "  %@ %@ %5.1f%%  reset %@%@", w.label, L("残り", "left"), w.remainingPercent, reset, w.active ? "" : "  (inactive)"))
            }
        }
        sema.signal()
    }
    sema.wait()
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let controller = MainActor.assumeIsolated { StatusController() }
app.run()
