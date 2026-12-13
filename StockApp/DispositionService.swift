
import Foundation

/// 處置股戰略：官方名單＋官方日線/法人/融資，評分規格 v3.1。
/// 抓取失敗時沿用最近一次成功快取並標示日期。
@MainActor
final class DispositionService: ObservableObject {
    @Published var result: DispositionResult?
    @Published var loading = false
    @Published var progress = ""
    @Published var errorText: String?
    @Published var usingCache = false

    private let cacheKey = "dispositionResult.v31"
    private let api = APIClient.shared

    init() {
        if let data = UserDefaults.standard.data(forKey: cacheKey),
           let cached = try? JSONDecoder().decode(DispositionResult.self, from: data) {
            result = cached
            usingCache = true
        }
    }

    func load(force: Bool = false) async {
        if loading { return }
        if !force, let r = result, r.statusDate == DateUtil.todayTaipei(),
           Date().timeIntervalSince(r.fetchedAt) < 3600 {
            return
        }
        loading = true
        errorText = nil
        defer { loading = false; progress = "" }
        do {
            progress = "抓取官方處置名單…"
            let list = try await api.fetchDispositionList()
            let statusDate = DateUtil.todayTaipei()
            let shown = list.filter { $0.end >= statusDate }
            let inDisp = shown.filter { $0.start <= statusDate && statusDate <= $0.end }
            let upcomingItems = shown.filter { $0.start > statusDate }

            // 先抓全部日線，asOf = 官方日線最新交易日
            var seriesMap: [String: ([DayBar], String)] = [:]
            for (i, item) in shown.enumerated() {
                progress = "抓取日線 \(i + 1)/\(shown.count)：\(item.name)"
                seriesMap[item.id] = await api.fetchTWSeries(code: item.code, board: item.board)
            }
            let lasts = seriesMap.values.compactMap { $0.0.last?.date }
            guard let asOf = lasts.max() else { throw URLError(.cannotParseResponse) }

            func scoreOne(_ item: DispositionItem) async -> ScoredStock? {
                guard let (bars, source) = seriesMap[item.id] else { return nil }
                let trimmed = bars.filter { $0.date <= asOf }
                guard trimmed.count >= 70, trimmed.last?.date == asOf else { return nil }
                // 籌碼：法人近 5 日（需滿 5 日）、融資近 5 日變化
                let last5 = trimmed.suffix(5).map { $0.date }
                var instSum = 0.0
                var instFound = 0
                for d in last5 {
                    if let v = await api.instNetLots(board: item.board, code: item.code, ymd: d) {
                        instSum += v; instFound += 1
                    }
                }
                let vol5Lots = trimmed.suffix(5).map { $0.volume }.reduce(0, +) / 1000
                let instRatio: Double? = (instFound == 5 && vol5Lots > 0) ? instSum / vol5Lots : nil
                let mNow = await api.marginBalance(board: item.board, code: item.code, ymd: trimmed[trimmed.count - 1].date)
                let mAgo = await api.marginBalance(board: item.board, code: item.code, ymd: trimmed[trimmed.count - 6].date)
                let marginChange: Double? = (mNow != nil && mAgo != nil) ? mNow! - mAgo! : nil
                return Scoring.score(item: item, series: trimmed, asOf: asOf,
                                     statusDate: statusDate, instRatio5: instRatio,
                                     marginChange5: marginChange, source: source)
            }

            progress = "計算評分…"
            var scored: [ScoredStock] = []
            for item in inDisp {
                if let s = await scoreOne(item) { scored.append(s) }
            }
            var upcoming: [ScoredStock] = []
            for item in upcomingItems {
                if let s = await scoreOne(item) { upcoming.append(s) }
            }
            scored = Scoring.rank(scored)

            // 雙刀配對簡版：前三名與大型權值股比相關性
            if scored.count * 5 >= max(inDisp.count, 1) * 4 {
                for i in 0..<min(3, scored.count) {
                    scored[i].pair = await pairSuggestion(
                        for: scored[i], bars: seriesMap[scored[i].item.id]?.0 ?? [])
                }
            }

            let res = DispositionResult(asOf: asOf, statusDate: statusDate,
                                        scored: scored, upcoming: upcoming,
                                        inDispositionCount: inDisp.count,
                                        fetchedAt: Date())
            result = res
            usingCache = false
            if let data = try? JSONEncoder().encode(res) {
                UserDefaults.standard.set(data, forKey: cacheKey)
            }
        } catch {
            if result != nil {
                usingCache = true
                errorText = "更新失敗，顯示最近一次成功資料。"
            } else {
                errorText = "資料抓取失敗，請檢查網路後下拉重新整理。"
            }
        }
    }

    private func pairSuggestion(for stock: ScoredStock, bars: [DayBar]) async -> PairSuggestion? {
        let peers: [(String, String)] = [("台積電", "2330"), ("鴻海", "2317"),
                                         ("聯發科", "2454"), ("大立光", "3008"),
                                         ("日月光投控", "3711")]
        let myRets = Scoring.returns(bars.suffix(61).map { $0.close })
        let myVol = Scoring.volatility(myRets)
        var best: PairSuggestion? = nil
        for (name, code) in peers where code != stock.item.code {
            let peerBars = await api.fetchTWDaily(code: code, board: "上市")
            guard peerBars.count >= 61 else { continue }
            let peerRets = Scoring.returns(peerBars.suffix(61).map { $0.close })
            let corr = Scoring.correlation(myRets, peerRets)
            if best == nil || corr > best!.correlation {
                let peerVol = Scoring.volatility(peerRets)
                let ratio = peerVol > 0 ? (myVol / peerVol * 10).rounded() / 10 : 1
                best = PairSuggestion(
                    peerName: name, peerCode: code, correlation: corr,
                    shortRatio: max(0.5, min(2.0, ratio)),
                    note: "做多 \(stock.item.name)、放空 \(name)，金額比約 1 : \(String(format: "%.1f", max(0.5, min(2.0, ratio))))（波動倒數配比）。價差收斂、出關後賣壓消化或任一邊觸停損時，兩邊同時了結；放空前確認融券資格與券源。")
            }
        }
        return best
    }
}
