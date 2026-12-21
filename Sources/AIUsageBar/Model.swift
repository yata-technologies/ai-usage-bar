import Foundation

/// 1つの上限枠（5時間・週など）の使用率。
struct UsageWindow {
    var label: String
    var percent: Double
    var resetsAt: Date?
    /// その枠が今の利用に効いているか。false はメニューに薄く出し、メニューバーの値には使わない。
    var active: Bool = true
    /// モデルや利用面に限った枠か（「週（Opus）」など）。
    var scoped: Bool = false
    var duration: TimeInterval?

    func projectedUsage(at now: Date) -> Double? {
        guard let duration, duration.isFinite, duration > 0, let resetsAt else { return nil }
        let remaining = resetsAt.timeIntervalSince(now)
        guard remaining > 0, remaining <= duration else { return nil }
        let elapsed = (duration - remaining) / duration
        if percent == 0 { return 0 }
        return elapsed > 0 ? percent / elapsed : .infinity
    }

    /// 今の時点の目安（枠の経過割合ぶん使ってよい量）に対する使用量の割合。1 で目安どおり。
    func budgetRatio(at now: Date) -> Double? {
        projectedUsage(at: now).map { $0 / 100 }
    }

    /// 今の時点での相対的な空き（0〜1）。目安に対してまだ使える割合で、目安を超えていれば 0。
    /// ペースが分からない枠は、上限に対する残り（100% − 使用率）で代える。
    func room(at now: Date) -> Double {
        if percent >= 100 { return 0 }
        if let ratio = budgetRatio(at: now) { return max(0, min(1, 1 - ratio)) }
        return max(0, min(1, 1 - percent / 100))
    }

    func pace(at now: Date) -> Pace {
        if let resetsAt, resetsAt <= now { return .unknown }
        if percent >= 100 { return .over }
        guard let projected = projectedUsage(at: now) else { return .unknown }
        if projected > 100 { return .over }
        return projected > 80 ? .tight : .comfortable
    }
}

enum Pace: Int {
    case unknown, comfortable, tight, over

    var label: String {
        switch self {
        case .unknown: return L("ペース不明", "Pace unknown")
        case .comfortable: return L("余裕あり", "On track with room")
        case .tight: return L("余裕少なめ", "Little room")
        case .over: return L("上限ペース超過・到達", "Over pace or at limit")
        }
    }
}

/// 1つのアカウント（Claude の個人・Team、OpenAI）の取得結果。
struct ProviderUsage {
    /// メニューバーに出す対象を覚えておくための識別子（`claude:<組織>` / `codex`）。
    var id: String
    var name: String
    var short: String
    var plan: String?
    var windows: [UsageWindow] = []
    var source: String = ""
    var fetchedAt = Date()
    var error: String?

    /// メニューバーで各タンクの横に出す1文字。Claude はプランの頭文字（max → M、team → T）。
    var badge: String {
        if name == "Claude", let p = plan?.first { return String(p).uppercased() }
        return String(name.prefix(1))
    }

    /// 「Claude（max）」のようにプランを添えた名前。
    var title: String {
        plan.map { L("\(name)（\($0)）", "\(name) (\($0))") } ?? name
    }

    /// 色を決める枠。有効な枠に加え、モデルに限らない枠（5時間・週全体）は is_active が false でも含める。
    /// 5時間枠は使っていない間 is_active が false になるが、使い始めればすぐ効くため。
    func headline(at now: Date) -> UsageWindow? {
        windows.filter { $0.active || !$0.scoped }.map { normalized($0, now: now) }.max { a, b in
            let left = (a.pace(at: now).rawValue, a.projectedUsage(at: now) ?? 0, a.percent)
            let right = (b.pace(at: now).rawValue, b.projectedUsage(at: now) ?? 0, b.percent)
            return left < right
        }
    }
}

/// 期限を過ぎた枠は 0% として扱う（取得元が古い場合に備える）。
func normalized(_ w: UsageWindow, now: Date = Date()) -> UsageWindow {
    guard let r = w.resetsAt, r <= now else { return w }
    var c = w
    c.percent = 0
    c.resetsAt = nil
    return c
}

func windowLabel(seconds: Double) -> String {
    switch Int(seconds) {
    case 18_000: return L("5時間", "5-hour")
    case 86_400: return L("1日", "Daily")
    case 604_800: return L("週", "Weekly")
    default:
        let h = seconds / 3600
        return h >= 24 ? L("\(Int(h / 24))日", "\(Int(h / 24))-day") : L("\(Int(h))時間", "\(Int(h))-hour")
    }
}

func parseISODate(_ s: String?) -> Date? {
    guard let s else { return nil }
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = f.date(from: s) { return d }
    f.formatOptions = [.withInternetDateTime]
    return f.date(from: s)
}

enum UsageError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        if case .message(let m) = self { return m }
        return nil
    }
}

/// HTTP GET して JSON の辞書を返す。
func getJSON(_ url: URL, headers: [String: String]) async throws -> [String: Any] {
    var req = URLRequest(url: url, timeoutInterval: 15)
    for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
    let (data, resp) = try await URLSession.shared.data(for: req)
    let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
    if status == 401 || status == 403 {
        throw UsageError.message(L("認証が切れています（HTTP \(status)）", "Authentication expired (HTTP \(status))"))
    }
    guard (200..<300).contains(status) else {
        throw UsageError.message("HTTP \(status)")
    }
    guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw UsageError.message(L("応答が JSON の辞書ではありません", "Response is not a JSON object"))
    }
    return obj
}

func num(_ v: Any?) -> Double? {
    switch v {
    case let d as Double: return d
    case let i as Int: return Double(i)
    case let n as NSNumber: return n.doubleValue
    case let s as String: return Double(s)
    default: return nil
    }
}

func shortTime(from d: Date) -> String {
    let f = DateFormatter()
    f.dateFormat = "M/d HH:mm"
    return f.string(from: d)
}
