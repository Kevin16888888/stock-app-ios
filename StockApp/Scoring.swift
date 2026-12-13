
import Foundation

enum Scoring {
    static func businessDays(from a: String, to b: String) -> Int {
        guard let da = DateUtil.parse(a), let db = DateUtil.parse(b), db >= da else { return 0 }
        var n = 0
        var cur = da
        let cal = Calendar(identifier: .gregorian)
        while cur <= db {
            let wd = cal.component(.weekday, from: cur) // 1=Sun ... 7=Sat
            if wd >= 2 && wd <= 6 { n += 1 }
            guard let next = cal.date(byAdding: .day, value: 1, to: cur) else { break }
            cur = next
        }
        return n
    }

    /// 依評分規格 v3.1；series 需至少 70 天且最後一天 = asOf。
    static func score(item: DispositionItem, series: [DayBar], asOf: String,
                      statusDate: String, instRatio5: Double?,
                      marginChange5: Double?, source: String) -> ScoredStock? {
        let bars = series.filter { $0.date <= asOf }
        guard bars.count >= 70, bars.last?.date == asOf else { return nil }
        let closes = bars.map { $0.close }
        let vols = bars.map { $0.volume }
        let close = closes[closes.count - 1]
        let ma20 = closes.suffix(20).reduce(0, +) / 20
        let ma60 = closes.suffix(60).reduce(0, +) / 60
        let variance = closes.suffix(20).map { ($0 - ma20) * ($0 - ma20) }.reduce(0, +) / 20
        let sd = sqrt(variance)
        let upper = ma20 + 2 * sd
        let lower = ma20 - 2 * sd
        let pctB = upper > lower ? (close - lower) / (upper - lower) : 0.5
        let ma20Ago = closes.dropLast(5).suffix(20).reduce(0, +) / 20
        let slope = ma20Ago > 0 ? ma20 / ma20Ago - 1 : 0
        let ret5 = close / closes[closes.count - 6] - 1

        guard let preIdx = bars.lastIndex(where: { $0.date < item.start }) else { return nil }
        let retSince = asOf < item.start ? 0.0 : close / closes[preIdx] - 1
        let upcoming = item.start > statusDate
        let dayIndex = upcoming ? 0 : businessDays(from: item.start, to: statusDate)
        let totalDays = businessDays(from: item.start, to: item.end)
        let remaining = upcoming ? totalDays : max(1, businessDays(from: statusDate, to: item.end))

        let vol20 = vols.suffix(20).reduce(0, +) / 20
        let volRatio = vol20 > 0 ? vols[vols.count - 1] / vol20 : Double.nan
        let inVols = asOf < item.start ? [] : bars.filter { $0.date >= item.start && $0.date <= asOf }.map { $0.volume }
        let preStart = max(0, preIdx - 19)
        let preVols = Array(vols[preStart...preIdx])
        var dispVolRatio: Double? = nil
        if !inVols.isEmpty && preVols.count >= 20 {
            let preAvg = preVols.reduce(0, +) / Double(preVols.count)
            if preAvg > 0 { dispVolRatio = (inVols.reduce(0, +) / Double(inVols.count)) / preAvg }
        }

        // 1. 處置階段 25
        var stage: Int
        if upcoming {
            stage = 10
        } else if remaining <= 1 {
            stage = retSince <= -0.10 ? 15 : (retSince <= 0.05 ? 10 : 6)
        } else if dayIndex <= 2 {
            stage = retSince <= -0.05 ? 23 : 10
        } else {
            stage = retSince <= -0.10 ? 20 : (retSince <= 0 ? 16 : 12)
        }
        if pctB > 0.85 && !upcoming { stage = min(stage, 10) }

        // 2. 布林通道 30（主要標準）
        var bb = pctB <= 0.10 ? 24 : pctB <= 0.25 ? 21 : pctB <= 0.50 ? 17
            : pctB <= 0.75 ? 12 : pctB <= 0.85 ? 8 : 4
        bb += slope > 0.02 ? 6 : slope > 0 ? 4 : slope > -0.02 ? 2 : 0
        bb = min(bb, 30)

        // 3. 量能 15
        var vol = volRatio.isNaN ? 6 : volRatio <= 0.3 ? 9 : volRatio <= 0.7 ? 8
            : volRatio <= 1.2 ? 6 : volRatio <= 2.0 ? 3 : 0
        if let d = dispVolRatio {
            vol += d <= 0.3 ? 6 : d <= 0.6 ? 5 : d <= 0.9 ? 3 : 0
        } else {
            vol += 3
        }
        vol = min(vol, 15)

        // 4. 籌碼 20
        var chip: Int
        if let r = instRatio5 {
            chip = r >= 0.03 ? 12 : r >= 0.01 ? 10 : r >= 0 ? 8
                : r >= -0.01 ? 6 : r >= -0.03 ? 4 : 2
        } else {
            chip = 6
        }
        if let m = marginChange5 {
            if m < 0 && ret5 < 0 { chip += 8 }
            else if m <= 0 { chip += 6 }
            else if ret5 <= 0 { chip += 3 }
        } else {
            chip += 4
        }
        chip = min(chip, 20)

        // 5. 趨勢與流動性 10
        let avgLots = vol20 / 1000
        var trend = (close > ma60 ? 4 : 0) + (ma20 > ma60 ? 2 : 0)
        trend += avgLots >= 3000 ? 4 : avgLots >= 1000 ? 3 : avgLots >= 300 ? 2 : avgLots >= 100 ? 1 : 0
        trend = min(trend, 10)

        return ScoredStock(
            item: item,
            parts: ScoreParts(stage: stage, bollinger: bb, volume: vol, chip: chip, trend: trend),
            close: close, percentB: pctB, ma20: ma20, ma60: ma60,
            bbUpper: upper, bbLower: lower, dayIndex: dayIndex,
            remainingDays: remaining, retSinceStart: retSince,
            volRatio: volRatio.isNaN ? 0 : volRatio, source: source, pair: nil)
    }

    static func rank(_ list: [ScoredStock]) -> [ScoredStock] {
        list.sorted {
            if $0.parts.total != $1.parts.total { return $0.parts.total > $1.parts.total }
            if $0.percentB != $1.percentB { return $0.percentB < $1.percentB }
            return $0.item.code < $1.item.code
        }
    }

    static func correlation(_ a: [Double], _ b: [Double]) -> Double {
        let n = min(a.count, b.count)
        guard n > 10 else { return 0 }
        let x = Array(a.suffix(n)), y = Array(b.suffix(n))
        let mx = x.reduce(0, +) / Double(n), my = y.reduce(0, +) / Double(n)
        var num = 0.0, dx = 0.0, dy = 0.0
        for i in 0..<n {
            num += (x[i] - mx) * (y[i] - my)
            dx += (x[i] - mx) * (x[i] - mx)
            dy += (y[i] - my) * (y[i] - my)
        }
        return dx > 0 && dy > 0 ? num / sqrt(dx * dy) : 0
    }

    static func returns(_ closes: [Double]) -> [Double] {
        guard closes.count > 1 else { return [] }
        return (1..<closes.count).map { closes[$0] / closes[$0 - 1] - 1 }
    }

    static func volatility(_ rets: [Double]) -> Double {
        guard rets.count > 5 else { return 0 }
        let m = rets.reduce(0, +) / Double(rets.count)
        return sqrt(rets.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(rets.count))
    }
}

enum DateUtil {
    static func parse(_ ymd: String) -> Date? {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd"
        f.timeZone = TimeZone(identifier: "Asia/Taipei")
        return f.date(from: ymd)
    }
    static func todayTaipei() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd"
        f.timeZone = TimeZone(identifier: "Asia/Taipei")
        return f.string(from: Date())
    }
    static func rocToYMD(_ s: String) -> String? {
        let p = s.trimmingCharacters(in: .whitespaces).split(separator: "/")
        guard p.count == 3, let y = Int(p[0]), let m = Int(p[1]), let d = Int(p[2]) else { return nil }
        return String(format: "%04d%02d%02d", y + 1911, m, d)
    }
    static func rocDigits(_ s: String) -> String? {
        let d = s.filter { $0.isNumber }
        guard d.count >= 7, let y = Int(d.dropLast(4)) else { return nil }
        return String(format: "%04d%@%@", y + 1911, String(d.dropLast(2).suffix(2)), String(d.suffix(2)))
    }
}
