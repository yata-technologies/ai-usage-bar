import AppKit

let args = CommandLine.arguments.dropFirst()

if args.contains("--version") {
    print(appVersion)
    exit(0)
}

if args.contains("--record-claude-usage") {
    do {
        try ClaudeProvider.recordUsage()
    } catch {
        let message = "Could not record Claude Code usage: \(error.localizedDescription)\n"
        FileHandle.standardError.write(Data(message.utf8))
        exit(1)
    }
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
            print("\(r.name) profile=\(r.profile ?? "-") plan=\(r.plan ?? "-") source=\(r.source) pace=\(pace)")
            if let e = r.error { print("  error: \(e)") }
            if !r.source.isEmpty { print("  as of: \(shortTime(from: r.fetchedAt))") }
            for w in r.currentWindows(at: now) {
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
