# Android 桌面模式與上游相容性

本分支基於 `2bb79522c`。本次核對的上游版本為 [0f52884c2](https://github.com/rustdesk/rustdesk/tree/0f52884c2675cb8c0e5ac6c750c12ce139150c9a)。此文件記錄本次核對的範圍，不代表上游已同意合併。

## 建置與執行

| 項目 | 核對結果 | 仍需驗證 |
| --- | --- | --- |
| Android 工具鏈 | 沿用 Compile / Target SDK 36、Min SDK 22、AGP 8.10.1、Kotlin 2.1.21。Android Flutter 3.24.5、NDK r28c 和 Rust 1.75 與[上游建置流程](https://github.com/rustdesk/rustdesk/blob/0f52884c2675cb8c0e5ac6c750c12ce139150c9a/.github/workflows/flutter-build.yml)相符。 | 本地 Docker 使用快取的 ARM64 原生庫，未執行全平台 GitHub Actions。 |
| Bridge 與 JNI | 本地用 Flutter 3.24.5 產生橋接碼，[官方流程](https://github.com/rustdesk/rustdesk/blob/0f52884c2675cb8c0e5ac6c750c12ce139150c9a/.github/workflows/bridge.yml)的預設橋接碼由 3.22.3 產生。3.22 與 3.44 的鎖檔補丁通過 git apply --check，JNI 名稱掃描未發現違規。 | 需在乾淨環境重跑官方 Bridge、Android 各 ABI 與共用 Dart 程式碼涉及的平台。 |
| [滑鼠捕獲](https://developer.android.com/develop/ui/views/touch-and-input/gestures/movement#pointer-capture) | API 26 起才開放捕獲。相對位移經倍率與縮放換算，沿用既有游標協定。 | 低於 API 26 的停用路徑、觸控板、實體滑鼠、多螢幕、失焦與拖曳中斷。 |
| [鍵盤捕獲](https://developer.android.com/reference/android/view/WindowManager.LayoutParams#setKeyboardCaptureEnabled(boolean)) | 公開介面自 36.1 提供。執行時反射檢查 getter 和 setter，避免在 36.0 直接引用。缺少 API 或權限時停用開關。 | 不同 OEM、輸入法、保留快捷鍵、Esc 長按、視窗失焦後的修飾鍵釋放。 |
| [背景音訊](https://developer.android.com/about/versions/17/changes/bg-audio) | 獨立 mediaPlayback 服務，由使用者在前景啟用。既有 MediaProjection 服務類型不變。 | 不同 Android 版本、拒絕通知、停止通知、斷線、重連及音訊焦點中斷。 |

使用者已在 Lenovo TB375FC、DerpFest 17 驗證前一版背景音訊及 v3 指標調整。新版選單入口與 Esc 行為仍需實機回歸。上游三筆新提交未改動 Android 工具鏈，CI 變更涉及草稿 PR 和取消重複執行。沒有文字衝突不代表已通過執行測試。

## 建議送審順序

1. 先在未修改的 master 重現最小化後被靜音，再獨立討論背景播放的預期行為、通知與停止條件。如果上游視為新功能，先取得同意。
2. 在[既有系統鍵討論](https://github.com/rustdesk/rustdesk/discussions/15635)說明平台支援、預設停用、退出方式與裝置測試矩陣。鍵盤與滑鼠分開提案，先確認維護者希望沿用哪個選單。
3. 靈敏度與加速度等滑鼠捕獲方案確定後再送。保留上游套件 ID、版本、Deep Link、簽章流程和 README，移除本分支專用建置工具及診斷介面，將新增字串接入既有翻譯系統。

[貢獻指南](https://github.com/rustdesk/rustdesk/blob/master/docs/CONTRIBUTING.md)與[功能審批政策](https://github.com/rustdesk/rustdesk/discussions/17223)要求先討論再實作新功能。這個 Fork 已有原型，提案時應明說，不能宣稱事前核准。[PR 範本](https://github.com/rustdesk/rustdesk/blob/master/.github/pull_request_template.md)還要求端對端證據、UI 影像、回歸範圍及不同供應商模型的交叉審查。正式提交前另需確認 DCO 簽署。

[PR #17667 的維護者回覆](https://github.com/rustdesk/rustdesk/pull/17667#issuecomment-7775002954)指出，單一平板驗證不足以支持影響全部 Android 裝置的鍵盤改動。[PR #17061](https://github.com/rustdesk/rustdesk/pull/17061)則是已合併的 Android 輸入權限修正。這些案例支持縮小改動範圍，無法推算本功能的合併機率。
