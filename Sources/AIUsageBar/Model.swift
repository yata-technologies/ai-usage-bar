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

    /// 上限に対する残り（0〜100%）。メニューバーのタンクもメニューの横バーも、この量を塗る。
    var remainingPercent: Double { max(0, min(100, 100 - percent)) }

    /// 「残り60%」。塗りの量と同じ値を文字で示す。
    var remainingText: String {
        let pct = Int(remainingPercent.rounded())
        return L("残り\(pct)%", "\(pct)% left")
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

/// 1つのローカル取得元の使用量。
struct ProviderUsage {
    /// メニューバーに出す対象を覚えておくための識別子。
    var id: String
    var name: String
    var short: String
    var plan: String?
    var profile: String?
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
        (profile ?? plan).map { L("\(name)（\($0)）", "\(name) (\($0))") } ?? name
    }

    func currentWindows(at now: Date) -> [UsageWindow] {
        windows.filter { $0.resetsAt.map { $0 > now } ?? true }
    }

    /// 色を決める枠。有効な枠に加え、モデルに限らない枠（5時間・週全体）は is_active が false でも含める。
    /// 5時間枠は使っていない間 is_active が false になるが、使い始めればすぐ効くため。
    func headline(at now: Date) -> UsageWindow? {
        currentWindows(at: now).filter { $0.active || !$0.scoped }.max { a, b in
            let left = (a.pace(at: now).rawValue, a.projectedUsage(at: now) ?? 0, a.percent)
            let right = (b.pace(at: now).rawValue, b.projectedUsage(at: now) ?? 0, b.percent)
            return left < right
        }
    }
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
