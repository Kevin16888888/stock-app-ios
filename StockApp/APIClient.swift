
import Foundation

/// 資料來源：台股以證交所／櫃買中心官方資料為主，FinMind 第一備援、Yahoo 最後備援；
/// 美股用 Yahoo Finance。與網頁版／Android 版相同端點與口徑。
final class APIClient {
    static let shared = APIClient()
    private var instCache: [String: [String: Double]] = [:]
    private var marginCache: [String: [String: Double]] = [:]
    private var dailyCache: [String: [DayBar]] = [:]

    // MARK: - 基礎抓取（重試 3 次）
    func fetchJSON(_ urlString: String) async throws -> Any {
        guard let url = URL(string: urlString) else { throw URLError(.badURL) }
        var lastError: Error = URLError(.unknown)
        for attempt in 0..<3 {
            do {
                var req = URLRequest(url: url)
                req.setValue("Mozilla/5.0 (iPhone) StockApp/1.0", forHTTPHeaderField: "User-Agent")
                req.setValue("application/json", forHTTPHeaderField: "Accept")
                req.timeoutInterval = 30
                let (data, _) = try await URLSession.shared.data(for: req)
                if data.isEmpty { throw URLError(.zeroByteResource) }
                return try JSONSerialization.jsonObject(with: data)
            } catch {
                lastError = error
                if attempt < 2 { try? await Task.sleep(nanoseconds: UInt64(1 << attempt) * 1_000_000_000) }
            }
        }
        throw lastError
    }

    private func num(_ v: Any?) -> Double {
        guard let v = v else { return .nan }
        if let d = v as? Double { return d }
        let s = "\(v)".replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "+", with: "")
            .trimmingCharacters(in: .whitespaces)
        if s.isEmpty || s == "--" || s == "-" { return .nan }
        return Double(s) ?? .nan
    }

    private func ordinary(_ code: String) -> Bool {
        code.count == 4 && code.allSatisfy { $0.isNumber } && !code.hasPrefix("00")
    }

    // MARK: - 處置名單（官方）
    func fetchDispositionList() async throws -> [DispositionItem] {
        var out: [DispositionItem] = []
        // 上市 TWSE
        let twse = try await fetchJSON("https://openapi.twse.com.tw/v1/announcement/punish")
        if let arr = twse as? [[String: Any]] {
            for r in arr {
                let code = (r["Code"] as? String ?? "").trimmingCharacters(in: .whitespaces)
                guard ordinary(code) else { continue }
                let period = r["DispositionPeriod"] as? String ?? ""
                let parts = period.components(separatedBy: CharacterSet(charactersIn: "～~"))
                guard parts.count >= 2,
                      let start = DateUtil.rocDigits(parts[0]),
                      let end = DateUtil.rocDigits(parts[1]) else { continue }
                out.append(DispositionItem(code: code, name: r["Name"] as? String ?? code,
                                           board: "上市", start: start, end: end,
                                           reason: r["ReasonsOfDisposition"] as? String ?? ""))
            }
        }
        // 上櫃 TPEx
        let tpex = try await fetchJSON("https://www.tpex.org.tw/openapi/v1/tpex_disposal_information")
        if let arr = tpex as? [[String: Any]] {
            var seen = Set<String>()
            for r in arr {
                let code = (r["SecuritiesCompanyCode"] as? String ?? "").trimmingCharacters(in: .whitespaces)
                let period = r["DispositionPeriod"] as? String ?? ""
                guard ordinary(code), !seen.contains(code + period) else { continue }
                seen.insert(code + period)
                let parts = period.components(separatedBy: CharacterSet(charactersIn: "～~"))
                guard parts.count >= 2,
                      let start = DateUtil.rocDigits(parts[0]),
                      let end = DateUtil.rocDigits(parts[1]) else { continue }
                out.append(DispositionItem(code: code, name: r["CompanyName"] as? String ?? code,
                                           board: "上櫃", start: start, end: end,
                                           reason: r["DispositionReasons"] as? String ?? ""))
            }
        }
        if out.isEmpty { throw URLError(.cannotParseResponse) }
        return out
    }

    // MARK: - 台股日線（官方，近 5 個月）
    func fetchTWDaily(code: String, board: String) async -> [DayBar] {
        let key = board + code
        if let cached = dailyCache[key] { return cached }
        var rows: [String: DayBar] = [:]
        let cal = Calendar(identifier: .gregorian)
        let now = Date()
        for back in stride(from: 4, through: 0, by: -1) {
            guard let d = cal.date(byAdding: .month, value: -back, to: now) else { continue }
            let y = cal.component(.year, from: d)
            let m = cal.component(.month, from: d)
            do {
                if board == "上市" {
                    let url = String(format: "https://www.twse.com.tw/rwd/zh/afterTrading/STOCK_DAY?date=%04d%02d01&stockNo=%@&response=json", y, m, code)
                    let json = try await fetchJSON(url) as? [String: Any]
                    for r in (json?["data"] as? [[Any]] ?? []) where r.count > 6 {
                        if let dt = DateUtil.rocToYMD("\(r[0])") {
                            let close = num(r[6])
                            if !close.isNaN { rows[dt] = DayBar(date: dt, close: close, volume: num(r[1])) }
                        }
                    }
                } else {
                    let url = String(format: "https://www.tpex.org.tw/www/zh-tw/afterTrading/tradingStock?code=%@&date=%04d/%02d/01&response=json", code, y, m)
                    let json = try await fetchJSON(url) as? [String: Any]
                    let tables = json?["tables"] as? [[String: Any]] ?? []
                    for r in (tables.first?["data"] as? [[Any]] ?? []) where r.count > 6 {
                        if let dt = DateUtil.rocToYMD("\(r[0])") {
                            let close = num(r[6])
                            // 上櫃成交量單位為張，換算為股
                            if !close.isNaN { rows[dt] = DayBar(date: dt, close: close, volume: num(r[1]) * 1000) }
                        }
                    }
                }
            } catch { continue }
        }
        let bars = rows.values.sorted { $0.date < $1.date }
        if bars.count >= 30 { dailyCache[key] = bars }
        return bars
    }

    /// 台股日線：官方優先，失敗依序 FinMind、Yahoo 備援。回傳 (bars, 來源標示)
    func fetchTWSeries(code: String, board: String) async -> ([DayBar], String) {
        let official = await fetchTWDaily(code: code, board: board)
        if official.count >= 70 {
            return (official, board == "上市" ? "證交所官方日線" : "櫃買中心官方日線")
        }
        if let fm = try? await fetchFinMindPrice(code: code), fm.count >= 30 {
            return (fm, "FinMind（備援，官方抓取不足）")
        }
        let symbol = code + (board == "上市" ? ".TW" : ".TWO")
        if let yh = try? await fetchYahoo(symbol: symbol), yh.count >= 30 {
            return (yh, "Yahoo Finance（最後備援）")
        }
        return (official, board == "上市" ? "證交所官方日線" : "櫃買中心官方日線")
    }

    func fetchFinMindPrice(code: String) async throws -> [DayBar] {
        let start = Calendar(identifier: .gregorian)
            .date(byAdding: .month, value: -6, to: Date()) ?? Date()
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        let url = "https://api.finmindtrade.com/api/v4/data?dataset=TaiwanStockPrice&data_id=\(code)&start_date=\(f.string(from: start))"
        let json = try await fetchJSON(url) as? [String: Any]
        var bars: [DayBar] = []
        for r in (json?["data"] as? [[String: Any]] ?? []) {
            let date = (r["date"] as? String ?? "").replacingOccurrences(of: "-", with: "")
            let close = num(r["close"])
            if date.count == 8 && !close.isNaN {
                bars.append(DayBar(date: date, close: close, volume: num(r["Trading_Volume"])))
            }
        }
        return bars.sorted { $0.date < $1.date }
    }

    func fetchYahoo(symbol: String) async throws -> [DayBar] {
        let encoded = symbol.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? symbol
        let url = "https://query1.finance.yahoo.com/v8/finance/chart/\(encoded)?range=6mo&interval=1d"
        let json = try await fetchJSON(url) as? [String: Any]
        let chart = json?["chart"] as? [String: Any]
        let result = (chart?["result"] as? [[String: Any]])?.first
        let stamps = result?["timestamp"] as? [Double] ?? []
        let quote = ((result?["indicators"] as? [String: Any])?["quote"] as? [[String: Any]])?.first
        let closes = quote?["close"] as? [Any] ?? []
        let volumes = quote?["volume"] as? [Any] ?? []
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd"
        f.timeZone = TimeZone(identifier: "Asia/Taipei")
        var bars: [DayBar] = []
        for i in 0..<min(stamps.count, closes.count) {
            let close = num(closes[i])
            if close.isNaN || close <= 0 { continue }
            let date = f.string(from: Date(timeIntervalSince1970: stamps[i]))
            let vol = i < volumes.count ? num(volumes[i]) : 0
            bars.append(DayBar(date: date, close: close, volume: vol.isNaN ? 0 : vol))
        }
        return bars.sorted { $0.date < $1.date }
    }

    // MARK: - 三大法人（官方逐日，張）
    func instNetLots(board: String, code: String, ymd: String) async -> Double? {
        let key = board + ymd
        if instCache[key] == nil {
            var table: [String: Double] = [:]
            do {
                if board == "上市" {
                    let url = "https://www.twse.com.tw/rwd/zh/fund/T86?date=\(ymd)&selectType=ALLBUT0999&response=json"
                    let json = try await fetchJSON(url) as? [String: Any]
                    for r in (json?["data"] as? [[Any]] ?? []) where r.count > 11 {
                        // 外資(4+7)+投信(10)+自營(11)，股→張
                        table["\(r[0])".trimmingCharacters(in: .whitespaces)] =
                            (num(r[4]) + num(r[7]) + num(r[10]) + num(r[11])) / 1000
                    }
                } else {
                    let dp = "\(ymd.prefix(4))/\(ymd.dropFirst(4).prefix(2))/\(ymd.suffix(2))"
                    let url = "https://www.tpex.org.tw/www/zh-tw/insti/dailyTrade?date=\(dp)&type=Daily&sect=AL&response=json"
                    let json = try await fetchJSON(url) as? [String: Any]
                    let tables = json?["tables"] as? [[String: Any]] ?? []
                    for r in (tables.first?["data"] as? [[Any]] ?? []) where r.count > 22 {
                        // 外資合計(10)+投信(13)+自營合計(22)，股→張
                        table["\(r[0])".trimmingCharacters(in: .whitespaces)] =
                            (num(r[10]) + num(r[13]) + num(r[22])) / 1000
                    }
                }
            } catch { table = [:] }
            instCache[key] = table
        }
        return instCache[key]?[code]
    }

    // MARK: - 融資餘額（官方逐日，張）
    func marginBalance(board: String, code: String, ymd: String) async -> Double? {
        let key = board + ymd
        if marginCache[key] == nil {
            var table: [String: Double] = [:]
            do {
                if board == "上市" {
                    let url = "https://www.twse.com.tw/rwd/zh/marginTrading/MI_MARGN?date=\(ymd)&selectType=STOCK&response=json"
                    let json = try await fetchJSON(url) as? [String: Any]
                    let tables = json?["tables"] as? [[String: Any]] ?? []
                    let data = tables.count > 1 ? (tables[1]["data"] as? [[Any]] ?? []) : []
                    for r in data where r.count > 6 {
                        table["\(r[0])".trimmingCharacters(in: .whitespaces)] = num(r[6])
                    }
                } else {
                    let dp = "\(ymd.prefix(4))/\(ymd.dropFirst(4).prefix(2))/\(ymd.suffix(2))"
                    let url = "https://www.tpex.org.tw/www/zh-tw/margin/balance?date=\(dp)&response=json"
                    let json = try await fetchJSON(url) as? [String: Any]
                    let tables = json?["tables"] as? [[String: Any]] ?? []
                    for r in (tables.first?["data"] as? [[Any]] ?? []) where r.count > 6 {
                        table["\(r[0])".trimmingCharacters(in: .whitespaces)] = num(r[6])
                    }
                }
            } catch { table = [:] }
            marginCache[key] = table
        }
        let v = marginCache[key]?[code]
        return (v == nil || v!.isNaN) ? nil : v
    }

    // MARK: - 台股目錄（中文名搜尋，FinMind TaiwanStockInfo，快取 7 天）
    func fetchTWDirectory() async -> [StockItem] {
        let key = "twDirectory.v1"
        let dateKey = "twDirectory.date"
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = UserDefaults.standard.object(forKey: dateKey) as? Date,
           Date().timeIntervalSince(saved) < 7 * 24 * 3600,
           let items = try? JSONDecoder().decode([StockItem].self, from: data) {
            return items
        }
        do {
            let json = try await fetchJSON(
                "https://api.finmindtrade.com/api/v4/data?dataset=TaiwanStockInfo") as? [String: Any]
            var items: [StockItem] = []
            var seen = Set<String>()
            for r in (json?["data"] as? [[String: Any]] ?? []) {
                let code = r["stock_id"] as? String ?? ""
                let name = r["stock_name"] as? String ?? ""
                let type = r["type"] as? String ?? ""
                guard code.count == 4, code.allSatisfy({ $0.isNumber }),
                      !name.isEmpty, !seen.contains(code) else { continue }
                seen.insert(code)
                let board = type == "tpex" ? "上櫃" : "上市"
                items.append(StockItem(name: name, code: code,
                                       symbol: code + (board == "上市" ? ".TW" : ".TWO"),
                                       market: "TW", board: board))
            }
            if !items.isEmpty {
                if let data = try? JSONEncoder().encode(items) {
                    UserDefaults.standard.set(data, forKey: key)
                    UserDefaults.standard.set(Date(), forKey: dateKey)
                }
                return items
            }
        } catch { /* 落回內建目錄 */ }
        return Catalog.tw
    }
}

enum Catalog {
    static let tw: [StockItem] = [
        ("台積電","2330"),("鴻海","2317"),("聯發科","2454"),("台達電","2308"),
        ("廣達","2382"),("富邦金","2881"),("國泰金","2882"),("中華電","2412"),
        ("長榮","2603"),("陽明","2609"),("聯電","2303"),("日月光投控","3711"),
        ("中鋼","2002"),("台塑","1301"),("玉山金","2884"),("緯創","3231"),("技嘉","2376")
    ].map { StockItem(name: $0.0, code: $0.1, symbol: $0.1 + ".TW", market: "TW", board: "上市") }

    static let us: [StockItem] = [
        ("輝達","NVDA","NVIDIA 英偉達"),("蘋果","AAPL","Apple"),("微軟","MSFT","Microsoft"),
        ("特斯拉","TSLA","Tesla"),("亞馬遜","AMZN","Amazon"),("谷歌","GOOGL","Google Alphabet"),
        ("臉書","META","Meta Facebook"),("台積電ADR","TSM","TSMC ADR"),("超微","AMD","AMD"),
        ("奈飛","NFLX","Netflix 網飛"),("博通","AVGO","Broadcom"),("甲骨文","ORCL","Oracle"),
        ("好市多","COST","Costco"),("標普500 ETF","SPY","S&P500"),("那斯達克100 ETF","QQQ","Nasdaq")
    ].map { StockItem(name: $0.0, code: $0.1, symbol: $0.1, market: "US", aliases: $0.2) }
}
