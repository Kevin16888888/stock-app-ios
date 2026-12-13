
import Foundation

struct StockItem: Codable, Hashable, Identifiable {
    var name: String
    var code: String
    var symbol: String
    var market: String // TW / US
    var board: String = "" // 上市 / 上櫃
    var aliases: String = ""
    var id: String { market + ":" + symbol }
    var isTW: Bool { market == "TW" }
}

struct DayBar: Codable, Hashable {
    var date: String // yyyyMMdd
    var close: Double
    var volume: Double // 股
}

struct DispositionItem: Codable, Hashable, Identifiable {
    var code: String
    var name: String
    var board: String // 上市 / 上櫃
    var start: String // yyyyMMdd
    var end: String
    var reason: String
    var id: String { code + start }
}

struct ScoreParts: Codable, Hashable {
    var stage: Int
    var bollinger: Int
    var volume: Int
    var chip: Int
    var trend: Int
    var total: Int { stage + bollinger + volume + chip + trend }
}

struct PairSuggestion: Codable, Hashable {
    var peerName: String
    var peerCode: String
    var correlation: Double
    var shortRatio: Double
    var note: String
}

struct ScoredStock: Codable, Hashable, Identifiable {
    var item: DispositionItem
    var parts: ScoreParts
    var close: Double
    var percentB: Double
    var ma20: Double
    var ma60: Double
    var bbUpper: Double
    var bbLower: Double
    var dayIndex: Int
    var remainingDays: Int
    var retSinceStart: Double
    var volRatio: Double
    var source: String
    var pair: PairSuggestion?
    var id: String { item.id }
    var isUpcoming: Bool { dayIndex == 0 }
    var buyZoneLow: Double { min(bbLower, ma20) }
    var buyZoneHigh: Double { max(bbLower, min(ma20, close)) }
    var stopLoss: Double { bbLower * 0.97 }
    var target1: Double { ma20 > close ? ma20 : bbUpper }
    var target2: Double { bbUpper }
}

struct DispositionResult: Codable {
    var asOf: String
    var statusDate: String
    var scored: [ScoredStock]      // 處置中且成功評分（已排名）
    var upcoming: [ScoredStock]    // 即將入關（不排名）
    var inDispositionCount: Int
    var fetchedAt: Date
    var complete: Bool {
        inDispositionCount > 0 && scored.count * 5 >= inDispositionCount * 4
    }
    var top3: [ScoredStock] { complete ? Array(scored.prefix(3)) : [] }
}

struct Analysis {
    var stock: StockItem
    var bars: [DayBar]
    var close: Double
    var ma20: Double
    var ma60: Double
    var bbUpper: Double
    var bbLower: Double
    var percentB: Double
    var volRatio: Double
    var source: String
    var signal: String {
        if percentB <= 0.2 && close >= ma60 { return "低位階：布林下軌附近且趨勢未破，可分批留意" }
        if percentB <= 0.2 { return "低位階但趨勢偏弱：接刀風險，部位宜小" }
        if percentB >= 0.85 { return "高位階：接近布林上軌，勿追高、持有者分批了結" }
        if close > ma20 && ma20 > ma60 { return "趨勢向上：回測月線不破可留意" }
        return "中性：等待布林位階或量價訊號更明確"
    }
}

enum Fmt {
    static func price(_ v: Double) -> String {
        v >= 100 ? String(format: "%.1f", v) : String(format: "%.2f", v)
    }
    static func pct(_ v: Double) -> String { String(format: "%+.1f%%", v * 100) }
    static func date(_ ymd: String) -> String {
        guard ymd.count == 8 else { return ymd }
        return "\(ymd.prefix(4))/\(ymd.dropFirst(4).prefix(2))/\(ymd.suffix(2))"
    }
}
