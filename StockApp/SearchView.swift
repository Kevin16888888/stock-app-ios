
import SwiftUI

@MainActor
final class WatchlistStore: ObservableObject {
    @Published var items: [StockItem] = [] {
        didSet {
            if let data = try? JSONEncoder().encode(items) {
                UserDefaults.standard.set(data, forKey: "watchlist.v1")
            }
        }
    }
    init() {
        if let data = UserDefaults.standard.data(forKey: "watchlist.v1"),
           let saved = try? JSONDecoder().decode([StockItem].self, from: data) {
            items = saved
        }
    }
    func contains(_ s: StockItem) -> Bool { items.contains { $0.id == s.id } }
    func toggle(_ s: StockItem) {
        if contains(s) { items.removeAll { $0.id == s.id } }
        else { items.append(s) }
    }
}

struct SearchView: View {
    @StateObject private var watchlist = WatchlistStore()
    @State private var query = ""
    @State private var directory: [StockItem] = Catalog.tw

    private var results: [StockItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return [] }
        let all = directory + Catalog.us
        let matched = all.filter {
            $0.name.contains(q) || $0.code.uppercased().hasPrefix(q.uppercased())
                || $0.aliases.uppercased().contains(q.uppercased())
        }
        if !matched.isEmpty { return Array(matched.prefix(30)) }
        // 查無目錄時，直接以代號查詢
        if q.count == 4 && q.allSatisfy({ $0.isNumber }) {
            return [StockItem(name: q, code: q, symbol: q + ".TW", market: "TW", board: "上市")]
        }
        if q.allSatisfy({ $0.isLetter || $0 == "-" }) {
            let code = q.uppercased()
            return [StockItem(name: code, code: code, symbol: code, market: "US")]
        }
        return []
    }

    var body: some View {
        NavigationStack {
            List {
                if !watchlist.items.isEmpty {
                    Section("自選") {
                        ForEach(watchlist.items) { s in
                            NavigationLink { StockDetailView(stock: s, watchlist: watchlist) } label: {
                                stockRow(s)
                            }
                        }
                    }
                }
                if !query.isEmpty {
                    Section("搜尋結果") {
                        if results.isEmpty {
                            Text("找不到，試試中文名稱或代號，例如：台積電、2330、AAPL")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(results) { s in
                            NavigationLink { StockDetailView(stock: s, watchlist: watchlist) } label: {
                                stockRow(s)
                            }
                        }
                    }
                } else {
                    Section("熱門台股") {
                        ForEach(Catalog.tw.prefix(10)) { s in
                            NavigationLink { StockDetailView(stock: s, watchlist: watchlist) } label: {
                                stockRow(s)
                            }
                        }
                    }
                    Section("熱門美股") {
                        ForEach(Catalog.us.prefix(10)) { s in
                            NavigationLink { StockDetailView(stock: s, watchlist: watchlist) } label: {
                                stockRow(s)
                            }
                        }
                    }
                }
            }
            .navigationTitle("搜尋／自選")
            .searchable(text: $query, prompt: "中文名稱或代號，例如：台積電、鴻海、2330、AAPL")
            .task { directory = await APIClient.shared.fetchTWDirectory() }
        }
    }

    private func stockRow(_ s: StockItem) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(s.name)
                Text(s.isTW ? "\(s.code)・\(s.board)" : "\(s.code)・美股")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if watchlist.contains(s) {
                Image(systemName: "star.fill").foregroundStyle(.yellow)
            }
        }
    }
}

struct StockDetailView: View {
    var stock: StockItem
    @ObservedObject var watchlist: WatchlistStore
    @State private var analysis: Analysis?
    @State private var errorText: String?
    @State private var loading = true

    var body: some View {
        List {
            if let a = analysis {
                Section("布林通道（主要標準）") {
                    row("收盤", Fmt.price(a.close))
                    row("布林 %B", String(format: "%.2f", a.percentB))
                    row("下軌／中軌（月線）／上軌",
                        "\(Fmt.price(a.bbLower))／\(Fmt.price(a.ma20))／\(Fmt.price(a.bbUpper))")
                    row("季線 MA60", Fmt.price(a.ma60))
                    row("量能（今日／20日均量）", String(format: "%.2f 倍", a.volRatio))
                    Text(a.signal).font(.subheadline)
                }
                Section("資料") {
                    Text("來源：\(a.source)").font(.footnote).foregroundStyle(.secondary)
                    Text("訊號為策略參考，不保證勝率或獲利。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else if loading {
                Text("載入行情中…")
            } else if let e = errorText {
                Text(e).foregroundStyle(.red)
            }
        }
        .navigationTitle("\(stock.name) \(stock.code)")
        .toolbar {
            Button {
                watchlist.toggle(stock)
            } label: {
                Image(systemName: watchlist.contains(stock) ? "star.fill" : "star")
            }
        }
        .task { await load() }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack { Text(label); Spacer(); Text(value).bold() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        let api = APIClient.shared
        var bars: [DayBar] = []
        var source = ""
        if stock.isTW {
            var board = stock.board.isEmpty ? "上市" : stock.board
            (bars, source) = await api.fetchTWSeries(code: stock.code, board: board)
            if bars.count < 30 && board == "上市" {
                board = "上櫃"
                (bars, source) = await api.fetchTWSeries(code: stock.code, board: board)
            }
        } else {
            bars = (try? await api.fetchYahoo(symbol: stock.symbol)) ?? []
            source = "Yahoo Finance"
        }
        guard bars.count >= 60 else {
            errorText = "行情資料不足或抓取失敗，請稍後再試。"
            return
        }
        let closes = bars.map { $0.close }
        let close = closes[closes.count - 1]
        let ma20 = closes.suffix(20).reduce(0, +) / 20
        let ma60 = closes.suffix(60).reduce(0, +) / 60
        let variance = closes.suffix(20).map { ($0 - ma20) * ($0 - ma20) }.reduce(0, +) / 20
        let sd = sqrt(variance)
        let upper = ma20 + 2 * sd
        let lower = ma20 - 2 * sd
        let pctB = upper > lower ? (close - lower) / (upper - lower) : 0.5
        let vol20 = bars.suffix(20).map { $0.volume }.reduce(0, +) / 20
        let volRatio = vol20 > 0 ? (bars.last?.volume ?? 0) / vol20 : 0
        analysis = Analysis(stock: stock, bars: bars, close: close, ma20: ma20, ma60: ma60,
                            bbUpper: upper, bbLower: lower, percentB: pctB,
                            volRatio: volRatio, source: source)
    }
}
