# 股票 App iOS 版

可直接安裝到 iPhone、不需透過 Muse 的原生 SwiftUI App。
與網頁版、Android APK 使用同一套處置股評分規格 **v3.1**。

## 功能（第一版）
- **處置戰略**：證交所／櫃買中心官方處置名單與日線、三大法人、融資資料，
  依 v3.1 評分顯示前三名候選與全部處置中分數、買賣觸發、停損／目標、
  雙刀配對簡版；標示評分資料日期、狀態日期與資料來源。
  成功評分未達八成時顯示資料不完整、暫不推薦。
- **搜尋／自選**：台股中文名稱或代號搜尋（FinMind 目錄）、美股代號，
  顯示布林 %B、月線／季線、量能與簡要訊號；自選存在手機本機。
- **說明**：評分標準、資料來源與風險提醒。
- 抓取失敗時沿用最近一次成功資料並標示。

## 重要限制（先讀）
- iOS 不能像 Android 直接安裝 APK。沒有 Apple 開發者帳號時，
  用免費 Apple ID 透過 **AltStore / SideStore 側載**，約 **7 天**需重新整理簽章
  （連同一 Wi-Fi 的電腦或 SideStore 的重新整理方式），且免費帳號同時最多 3 個側載 App。
- 本專案在 GitHub Actions（macOS）建置出 **unsigned IPA**，
  AltStore/SideStore 安裝時會用你的 Apple ID 重新簽章。
- 之後有 Apple 開發者帳號（每年 99 美元）可改用 TestFlight，免 7 天限制。

## 取得 IPA（GitHub Actions）
1. 在 GitHub 建立一個 repository（可設 private）。
2. 解壓 zip 後，把 `stock-app-ios` 資料夾**裡面**的全部檔案上傳到 repo 根目錄（包含 `.github/workflows/build-ipa.yml`，
   注意 `.github` 是隱藏資料夾，上傳時不要漏掉）。
3. 到 repo 的 **Actions** 分頁，選「Build unsigned IPA」→ **Run workflow**
   （或 push 到 main 自動執行）。
4. 等建置完成（約數分鐘），在該次執行頁面下方 **Artifacts** 下載
   `StockApp-unsigned-ipa`，解壓得到 `StockApp-unsigned.ipa`。

## 安裝到 iPhone（AltStore / SideStore）
詳細步驟見 [安裝說明.md](安裝說明.md)。

## 專案結構
- `project.yml`：XcodeGen 專案定義（CI 會自動產生 `.xcodeproj`）
- `StockApp/`：SwiftUI 原始碼（Models / APIClient / Scoring / Views）
- `.github/workflows/build-ipa.yml`：macOS 建置 unsigned IPA

## 免責
分數是相對排名與策略候選，不是勝率保證；處置股不能當沖、可能需預收款券。
投資決策請自行評估風險。
