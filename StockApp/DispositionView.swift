
import SwiftUI

struct DispositionView: View {
    @StateObject private var service = DispositionService()

    var body: some View {
        NavigationStack {
            List {
                if let r = service.result {
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("評分公式 v3.1（與網頁版／Android 版共用）")
                                .font(.subheadline).bold()
                            Text("評分資料日期 \(Fmt.date(r.asOf))｜狀態日期 \(Fmt.date(r.statusDate))")
                            Text("已評分 \(r.scored.count)／處置中 \(r.inDispositionCount) 檔")
                            Text("資料來源：證交所／櫃買中心官方資料為主，FinMind／Yahoo 備援逐檔標示")
                                .font(.caption).foregroundStyle(.secondary)
                            if service.usingCache {
                                Text("目前顯示最近一次成功資料，下拉可重新整理。")
                                    .font(.caption).foregroundStyle(.orange)
                            }
                        }
                        .font(.footnote)
                    }
                    if r.complete {
                        Section("前三名候選（策略候選，不是勝率保證）") {
                            ForEach(Array(r.top3.enumerated()), id: \.element.id) { idx, s in
                                NavigationLink {
                                    ScoredDetailView(stock: s)
                                } label: {
                                    ScoredRow(rank: idx + 1, stock: s)
                                }
                            }
                        }
                    } else {
                        Section {
                            Text("資料不完整（成功評分未達八成），暫不推薦。")
                                .foregroundStyle(.orange)
                        }
                    }
                    Section("全部處置中（依分數排序）") {
                        ForEach(r.scored) { s in
                            NavigationLink {
                                ScoredDetailView(stock: s)
                            } label: {
                                ScoredRow(rank: nil, stock: s)
                            }
                        }
                    }
                    if !r.upcoming.isEmpty {
                        Section("即將入關（顯示但不列入前三名）") {
                            ForEach(r.upcoming) { s in
                                NavigationLink {
                                    ScoredDetailView(stock: s)
                                } label: {
                                    ScoredRow(rank: nil, stock: s)
                                }
                            }
                        }
                    }
                } else if service.loading {
                    Section { Text(service.progress.isEmpty ? "載入中…" : service.progress) }
                } else if let e = service.errorText {
                    Section { Text(e).foregroundStyle(.red) }
                }
                if service.loading && service.result != nil {
                    Section { Text(service.progress).font(.footnote).foregroundStyle(.secondary) }
                }
                if let e = service.errorText, service.result != nil {
                    Section { Text(e).font(.footnote).foregroundStyle(.orange) }
                }
            }
            .navigationTitle("處置股戰略")
            .refreshable { await service.load(force: true) }
            .task { await service.load() }
        }
    }
}

struct ScoredRow: View {
    var rank: Int?
    var stock: ScoredStock
    var body: some View {
        HStack {
            if let rank = rank {
                Text("\(rank)").font(.title3).bold()
                    .frame(width: 28)
                    .foregroundStyle(.purple)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("\(stock.item.name) \(stock.item.code)")
                    .font(.headline)
                Text(stock.isUpcoming
                     ? "\(Fmt.date(stock.item.start)) 起處置"
                     : "處置第 \(stock.dayIndex) 天・剩 \(stock.remainingDays) 天・收盤 \(Fmt.price(stock.close))・%B \(String(format: "%.2f", stock.percentB))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(stock.parts.total)")
                .font(.title3).bold()
                .foregroundStyle(stock.parts.total >= 70 ? .green : .primary)
            Text("分").font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct ScoredDetailView: View {
    var stock: ScoredStock
    var body: some View {
        List {
            Section("總分 \(stock.parts.total)（相對排名，不是勝率）") {
                partRow("處置階段", stock.parts.stage, 25,
                        stock.isUpcoming ? "尚未入關，等入關後跌勢浮現再評估"
                            : "第 \(stock.dayIndex) 天，剩 \(stock.remainingDays) 天，入關以來 \(Fmt.pct(stock.retSinceStart))")
                partRow("位階／布林通道（主要標準）", stock.parts.bollinger, 30,
                        "%B \(String(format: "%.2f", stock.percentB))，下軌 \(Fmt.price(stock.bbLower))／中軌 \(Fmt.price(stock.ma20))／上軌 \(Fmt.price(stock.bbUpper))")
                partRow("量能變化", stock.parts.volume, 15,
                        "今日量為 20 日均量 \(String(format: "%.2f", stock.volRatio)) 倍")
                partRow("籌碼（法人／融資）", stock.parts.chip, 20, "三大法人近 5 日與融資變化")
                partRow("趨勢與流動性", stock.parts.trend, 10,
                        "收盤 \(Fmt.price(stock.close))，季線 \(Fmt.price(stock.ma60))")
            }
            Section("買賣劇本（觸發條件）") {
                Text("分批低接區 \(Fmt.price(stock.buyZoneLow))–\(Fmt.price(stock.buyZoneHigh))：跌至下軌附近止跌（收紅或量縮）買第一批，勿一次押滿。")
                Text("加碼：收盤站回月線 \(Fmt.price(stock.ma20)) 以上且不破，可加第二批。")
                Text("停利：漲至 \(Fmt.price(stock.target1)) 先了結一部分，觸及上軌 \(Fmt.price(stock.target2)) 分批獲利。")
                Text("停損：收盤跌破 \(Fmt.price(stock.stopLoss)) 出場，不凹單。")
                Text("出關賣壓：出關前已大漲先賣一部分；出關首日開高走低或量增不漲，先賣，除非漲停鎖死。")
                Text("部位：單檔不超過總資金 5–10%，分 3 批；處置期間不能當沖、約每 2 分鐘撮合，部分需預收款券。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let pair = stock.pair {
                Section("雙刀配對（簡版）") {
                    Text("配對股：\(pair.peerName) \(pair.peerCode)，近 60 日相關性 \(String(format: "%.2f", pair.correlation))")
                    Text(pair.note).font(.footnote)
                }
            }
            Section("資料") {
                Text("處置期間 \(Fmt.date(stock.item.start))–\(Fmt.date(stock.item.end))（\(stock.item.board)）")
                Text("原因：\(stock.item.reason)").font(.footnote)
                Text("來源：\(stock.source)").font(.footnote).foregroundStyle(.secondary)
                Text("不保證勝率或獲利，投資決策請自行評估風險。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("\(stock.item.name) \(stock.item.code)")
    }

    private func partRow(_ label: String, _ score: Int, _ maxScore: Int, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label)
                Spacer()
                Text("\(score)/\(maxScore)").bold()
            }
            Text(note).font(.caption).foregroundStyle(.secondary)
        }
    }
}
