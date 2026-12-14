# 🚌 香港巴士「回家雷達」（TransitApp · iOS）

一款專為香港通勤族打造的零點擊 **「回家雷達」** iOS 原生應用（SwiftUI + WidgetKit）：
透過即時定位 + 本地 SQLite 離線索引，在桌面 2×2 / 4×2 與鎖屏小組件上直接顯示**當下最快回家的九巴（KMB）與城巴（Citybus）路線與倒數時間**。

採用 **Pastel Lab（晴空粉彩） × Pure Graphite（純粹石墨）** 雙主題系統，零伺服器成本、免 API Key。

---

## 📁 專案結構
- `Shared/`：主 App 與 Widget Extension 共用的核心層（`ThemeTokens`、SQLite 離線索引 `BusIndexStore`、九巴/城巴即時 `BusETAClient`、`LocationProvider`、`RadarEngine`、`DebugLogger`）
- `TransitApp/`：主 App 介面（無實心頂欄 `FloatingPillHeader`、路線焦點卡片、互動地圖標記目的地、設定與無 Mac 真機除錯面板）
- `TransitWidgetExtension/`：iOS 17+ 桌面 2×2 / 4×2 小組件、鎖屏 `accessoryRectangular` 小組件，以及 `AppIntent` 一鍵刷新（嚴守 < 30MB 記憶體紅線）
- `project.yml`：XcodeGen 工程設定檔
- `.github/workflows/build-ipa.yml`：GitHub Actions 免費 macOS 雲端打包 `.ipa` 腳本
- `scripts/verify_radar.py`：Windows 本地驗證腳本（用真實香港座標測試九巴/城巴即時 ETA 演算法）

---

## 🖥️ 純 Windows 開發 → 免費自簽安裝到 iPhone 步驟

### 1. 推送到 GitHub 並雲端打包 `.ipa`
1. 在 GitHub 建立一個私有或公開倉庫，將 `e:\TransitApp` 推送到 `main` 分支。
2. 進入倉庫的 **Actions** 頁籤，等待 **Build Unsigned iOS IPA** 執行完成（約 2–3 分鐘）。
3. 在該次執行的 **Artifacts** 下載 `TransitApp-unsigned-ipa.zip`，解壓得到 `TransitApp-unsigned.ipa`。

### 2. 在 Windows 用免費 Apple ID 自簽裝上 iPhone
推薦使用 **Sideloadly**（最簡單）或 **SideStore**（支援在 iPhone 上連 Wi-Fi 自動續簽，免每 7 天插線）：
1. 用 USB 將 iPhone 連接到 Windows 電腦，信任此電腦並開啟 iPhone 的「設定 → 隱私權與安全性 → 開發者模式」。
2. 打開 Sideloadly，拖入 `TransitApp-unsigned.ipa`，登入你的免費 Apple ID，點 **Start** 完成簽名與安裝。
   - **App ID 額度說明**：主 App（1 個）+ Widget Extension（1 個）共佔 **2 個 App ID**，完全在免費 Apple ID 的 3 個額度內！
3. 安裝完成後，前往 iPhone「設定 → 一般 → VPN 與裝置管理」信任你的 Apple ID 憑證。

### 3. 首次使用設定
1. 打開「回家雷達」App，允許定位權限。
2. 點「先在地圖標記你的家」，搜尋屋苑或拖動地圖標記位置並儲存。
3. App 會自動下載九巴與城巴離線站點索引並建立本地 SQLite（約數秒）。
4. 長按 iPhone 桌面新增 **「香港巴士回家雷達」** 2×2 或 4×2 小組件，即可享受零點擊回家雷達！

> **真機除錯提示**：若想檢查主 App 與 Widget 的 App Group 互通狀態、GPS 精度或九巴/城巴 API 耗時，可在 App 右上角「設定 → 診斷與除錯面板（Developer Debug）」直接檢視並一鍵複製日誌。

---

## 🧪 在 Windows 本地先測試演算法
```powershell
python scripts/verify_radar.py
# 或自訂起點與終點經緯度（例如銅鑼灣 -> 觀塘）：
python scripts/verify_radar.py --from 22.2800,114.1845 --to 22.3122,114.2251 --radius 500
```
