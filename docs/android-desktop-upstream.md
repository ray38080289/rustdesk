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

### v6 驗證範圍

使用者已回報在 Lenovo TB375FC（DerpFest Android 17）測試 v6。ARM64 Docker 建置和 27 項自動化測試通過，涵蓋個別取消勾選、系統 UI 切換、跨連線偏好、靜音與斷線。其他 ROM、Android 版本與輸入裝置尚待驗證。操作圖用來說明功能，正式 PR 仍需實機錄影或截圖。

## 分開提案的範圍

1. **背景音訊**。針對 [Android 17 背景音訊限制](https://developer.android.com/about/versions/17/changes/bg-audio)，討論播放服務、靜音、通知與斷線。這與 [iOS 保持連線的需求](https://github.com/rustdesk/rustdesk/discussions/13019)屬於不同平台與生命週期。
2. **外接滑鼠捕獲**。[PR #17366](https://github.com/rustdesk/rustdesk/pull/17366) 已處理原生指標捕獲、系統游標與相對滑鼠模式，本分支不另送相同功能。相關案例包括 [DeX 全螢幕頂欄](https://github.com/rustdesk/rustdesk/discussions/13309)、[鍵盤保護套的觸控板事件](https://github.com/rustdesk/rustdesk/issues/17320)與[既有捕獲嘗試](https://github.com/rustdesk/rustdesk/pull/17342)。這些情況需要各自重現。
3. **實體鍵盤與快捷鍵**。依[維護者在 #11604 的指示](https://github.com/rustdesk/rustdesk/discussions/11604#discussioncomment-12987120)，將實體鍵盤案例補充至 [#11333](https://github.com/rustdesk/rustdesk/discussions/11333)。舊版 Android 的虛擬 Win 鍵是另一條輸入路徑。另見 [#15635](https://github.com/rustdesk/rustdesk/discussions/15635)、 [#8317](https://github.com/rustdesk/rustdesk/discussions/8317) 和 [#10676](https://github.com/rustdesk/rustdesk/discussions/10676) 的 Alt+Tab 案例。保留系統能力與權限檢查。
4. **靈敏度與動態加速度**。已有相關需求，暫不另開提案。參照 [#14201](https://github.com/rustdesk/rustdesk/discussions/14201)、[#17456](https://github.com/rustdesk/rustdesk/discussions/17456) 和 [#5845](https://github.com/rustdesk/rustdesk/discussions/5845)。v6 只縮放已捕獲的實體指標位移，不會修改觸控手勢。

上游版本應沿用原套件 ID、版本、Deep Link、簽章與 README，排除本分支專用工具，將介面字串接入既有翻譯系統。

[貢獻指南](https://github.com/rustdesk/rustdesk/blob/master/docs/CONTRIBUTING.md)與[功能審批政策](https://github.com/rustdesk/rustdesk/discussions/17223)要求先討論再實作新功能。這個 Fork 已有原型，提案時應明說，不能宣稱事前核准。[PR 範本](https://github.com/rustdesk/rustdesk/blob/master/.github/pull_request_template.md)還要求端對端證據、UI 影像、回歸範圍及不同供應商模型的交叉審查。正式提交前另需確認 DCO 簽署。

[PR #17667 的維護者回覆](https://github.com/rustdesk/rustdesk/pull/17667#issuecomment-7775002954)指出，單一平板驗證不足以支持影響全部 Android 裝置的鍵盤改動。[PR #17061](https://github.com/rustdesk/rustdesk/pull/17061)則是已合併的 Android 輸入權限修正。這些案例支持縮小改動範圍，無法推算本功能的合併機率。

## AI 協作與審查

本分支的程式、測試與文件由 OpenAI Codex 協助製作。這項揭露與上游要求的獨立交叉審查分開記錄。送功能 PR 時，應依[上游範本](https://github.com/rustdesk/rustdesk/blob/master/.github/pull_request_template.md#ai-cross-review)提供兩家不同供應商的最新旗艦模型以高推理強度審閱同一份變更。排除撰碼模型和自動審查機器人，列出確切版本、推理強度、各自完整輸出及每項意見的處理理由。本分支尚未完成這項審查。
