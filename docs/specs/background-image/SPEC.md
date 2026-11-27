---
id: spec-background-image
title: seaglass.nvim：VSCode 式的編輯器背景圖
status: approved
created: 2026-11-27
updated: 2026-11-27
author: Miyago
tags: [neovim, plugin, kitty-graphics, ghostty, tmux]
priority: medium
---

# seaglass.nvim：VSCode 式的編輯器背景圖

## Background

VSCode 的 background 擴充可以在設定裡指定背景圖、透明度和模糊，Miyago 在 VSCode 實際用的是全視窗單張圖加透明度與模糊（`background.windowBackgrounds`、`backgroundOpacity`、`backgroundBlur`）。nvim 這邊目前只有兩種狀態：

- `edge` 主題鋪滿不透明底色，看不到任何圖。
- `<F1>` 切透明底色，露出 Ghostty config 的 `background-image`。這張圖是整個 Ghostty 共用的，不能在 nvim 裡換圖、調濃度或模糊，也跟著 shell 一起出現。

目標是做一個公開發布的 nvim 套件：在 nvim 設定裡指定圖、濃度、模糊，圖只出現在 nvim 裡。Miyago 的 nvim 直接在 Ghostty 開和在 tmux 裡開都有，第一版兩邊都要能用。

### 可行性實測（2026-11-27，Ghostty 1.4.0、nvim 0.12.4、tmux 3.7b）

用 kitty graphics protocol 把圖放在 (1,1)、鋪滿 grid，經 `vim.api.nvim_ui_send` 送出，截圖確認：

- `z=-1073741825`（低於 cell 背景）時，CursorLine、Visual、有 bg 的 float、statusline 都畫在圖上面；`z=-1` 會把 cell 背景一起蓋掉，不能用。
- `<C-e>`、`<C-d>`、vsplit 內捲動、開 float，圖都固定不動，不需要處理。
- `<C-l>`、`:mode`、視窗 resize 會清掉圖，而且連圖片資料一起刪，只重送 placement（`a=p`）沒用，要整段 `a=T` 重送。用 `t=f` 傳檔案路徑，重送成本很低。
- 放圖與重送都不會讓 TUI 游標錯位。
- tmux 用 passthrough 包裝可以顯示，但切 tmux window 時圖會殘留，nvim 啟動當下第一次送圖會漏，tmux 狀態列的高度要扣掉。

可用的序列：`ESC[s ESC[1;1H ESC_Ga=T,t=f,f=100,i=<id>,p=1,c=<cols>,r=<rows>,z=-1073741825,C=1,q=2;<base64 path> ESC\ ESC[u`。

## Requirements (EARS)

- **R1**：When 套件啟用且設定了 `image`，the plugin shall 把圖鋪滿整個 nvim grid，放在 cell 背景與文字底下，讓 CursorLine、Visual、float、statusline 照常蓋在圖上。
- **R2**：When 產生背景圖，the plugin shall 用 `magick` 把原圖依 `fit`（`cover` 預設、`contain`）縮放置中到 grid 的像素大小，套上 `blur`，再以 `opacity` 合成到主題 `Normal` 的底色上，輸出一張不透明 PNG。結果依「來源路徑、mtime、尺寸、opacity、blur、fit、底色」快取在 `stdpath("cache")/seaglass/`。
- **R3**：While 套件啟用，the plugin shall 清掉 `clear_groups`（預設 `Normal`、`NormalNC`、`SignColumn`、`EndOfBuffer`、`FoldColumn`）的底色，讓圖露出來；`NormalFloat` 保留底色。
- **R4**：When `ColorScheme` 觸發，the plugin shall 讀取新主題的 `Normal` 底色、重新合成圖、重新清底色並重送。
- **R5**：When 發生 `VimResized`、`VimResume`、`:mode`、`:redraw!`、`<C-l>`，the plugin shall 重送整段 `a=T`；尺寸改變時先換成新尺寸的圖。捲動、分割、開關 float 不重送。
- **R6**：When 使用者執行 `:Seaglass disable` 或關閉 toggle，the plugin shall 刪除這張圖，並重新套用目前的 colorscheme 還原主題底色。`VimLeavePre` 時一律刪圖。
- **R7**：Where nvim 跑在 tmux 裡，the plugin shall 用 passthrough 包裝、依 `pane_left`/`pane_top` 換算絕對位置；`FocusLost` 時把圖收掉、`FocusGained` 時重送；啟動時在 `UIEnter` 之後送第一次，不漏圖。
- **R8**：When 同一個終端裡有多個 nvim（例如 tmux 多個 pane），the plugin shall 讓每個 instance 用不同的 image id，彼此不覆蓋、不誤刪。
- **R9**：If 終端不支援 kitty graphics、tmux 沒開 `allow-passthrough`、找不到 `magick`、圖檔不存在，或在 SSH 連線裡，then the plugin shall 只提示一次並維持主題原樣，不報錯。`:checkhealth seaglass` 列出各項檢查結果。
- **R10**：The plugin shall 提供 `:Seaglass enable|disable|toggle`、`:Seaglass image <path>`（路徑補全，執行時換圖），以及對應的 Lua API。
- **R12**：When 使用者執行 `:Seaglass opacity <0~1>` 或 `:Seaglass blur <sigma>`，the plugin shall 在執行中調整濃度或模糊、重新合成並重送；不帶數值時顯示目前的值。設定值超出範圍時提示並忽略。（2026-11-27 Miyago 追加，排在 Phase 3）
- **R13**：Where 設定 `dim`（0 到 1，預設 0），the plugin shall 在合成前先把圖的 RGB 乘上 `(1 - dim)`，再以 `opacity` 疊到主題底色上；`dim` 為 0 時輸出與快取完全不變，`setup` 把值夾在 0 到 1，`:Seaglass dim [0-1]` 與 `dim()` 可在執行中調整或讀取。（2026-11-27 Miyago 追加：圖太亮時壓暗圖，不用降 opacity）
- **R14**：When 快取沒命中而產生背景圖，the plugin shall 在 3179x1856、blur 2 或 40 下於 0.5 秒內完成 `magick`，輸出與舊流程的正規化 RMSE 小於 0.005。做法：所有處理在 `1/f` 尺寸完成，`f = max(blur/4, 原圖放大倍率)`、sigma 同步除以 `f`，最後以 triangle 放大一次；PNG 壓縮等級 1。（2026-11-27，實測 blur 2 由 1.68 秒降到 0.41 秒）
- **R15**：When 產生新圖成功，the plugin shall 在傳圖給終端之後只保留 mtime 最新的 8 張 `*.png`，刪除其餘（`.tmp` 不碰、刪失敗略過）；快取命中時 shall 更新該檔 mtime。（2026-11-27 Miyago 同意追加）
- **R11**：When 產生背景圖，the plugin shall 非同步執行 `magick`，不阻塞 nvim 啟動與輸入。

## Non-goals

- 不做每個分割各自一張圖（VSCode 的 `background.editor`）、輪播、隨機、定時換圖。
- 不支援網址圖片、GIF 動畫。
- 不支援 sixel、iTerm2 圖片協定，也不支援 Neovide 等 GUI。
- 不支援 SSH 遠端：`t=f` 需要終端讀得到本機檔案。
- 不提供置中以外的對齊位置。
- 不支援 Neovim 0.12 以前的版本（依賴 `nvim_ui_send`）。

## Alternatives Considered

### 方案 A：改 Ghostty config 的 `background-image` 再 reload

不選。圖是整個 Ghostty 共用的，所有視窗和 shell 一起變，也沒有可靠的方式從 nvim 觸發 reload。

### 方案 B：kitty graphics，`z=-1`

不選。實測會把 CursorLine、選取、statusline 的底色一起蓋掉。

### 方案 C：kitty unicode placeholder

不選。placeholder 本身佔用 cell，沒辦法墊在文字底下。

### 方案 D：kitty graphics，`z=-1073741825`，清屏事件後重送（採用）

實測滿足 R1 與捲動、分割時的穩定性，唯一成本是清屏事件後要重送。

## Rabbit Holes

1. 不要在 `WinScrolled` 或每次重繪時重送：實測捲動與分割不會移動圖，重送只會造成閃爍。
2. 只送 `a=p` 救不回被清掉的圖，一定要整段 `a=T`。
3. 不要把 PNG 內容 base64 塞進序列，只傳檔案路徑（`t=f`）。
4. tmux passthrough 內部的每個 `ESC` 都要加倍；游標移動也要包在 passthrough 裡，所以位置要自己加上 pane 的偏移。
5. grid 的像素大小：先試 `ioctl(TIOCGWINSZ)`，拿不到再用 `CSI 16 t` 查 cell 大小，最後才假設 cell 寬高比 1:2。nvim 0.10 之後 server 與 TUI 分屬不同 process，要先確認 server 拿得到 tty。
6. 合成用主題底色做成不透明圖，不要輸出半透明 PNG：Ghostty 自己的 `background-image` 會從底下透出來，兩張圖疊在一起。

## Architecture

```
lua/seaglass/
  init.lua       setup、設定、狀態、autocmd、:Seaglass 指令與 Lua API
  image.lua      grid 像素大小、快取 key、magick 指令組裝與非同步執行
  kitty.lua      傳送與刪除序列、tmux passthrough 與 pane 偏移、nvim_ui_send
  highlight.lua  讀主題底色、清底色、還原
  tmux.lua       偵測、查 pane 資訊與可見性、登記 @seaglass／@seaglass_sync
  health.lua     :checkhealth seaglass
doc/seaglass.txt
tests/           headless 單元測試（序列字串、tmux 包裝、快取 key、magick 參數、highlight、toggle 狀態）
```

資料流：`setup` → `UIEnter` → 讀 `Normal` 底色與 grid 像素大小 → 查快取，沒有就非同步跑 `magick` → 清底色 → 送 `a=T`。之後由 R4、R5、R7 的事件觸發重送或重新合成。

設定：

```lua
require("seaglass").setup({
  image = "~/Pictures/bg.png", -- 必填
  opacity = 0.2,               -- 圖的濃度，0 到 1
  blur = 0,                    -- 高斯模糊 sigma（px）
  dim = 0,                     -- 合成前先壓暗圖，0 到 1，0 為不壓暗
  fit = "cover",               -- "cover" | "contain"
  enabled = true,              -- setup 後自動啟用
  clear_groups = { "Normal", "NormalNC", "SignColumn", "EndOfBuffer", "FoldColumn" },
})
```

### tmux 同步機制（Phase 3）

FocusLost 在「同 window 左 nvim、右 shell、游標在右」時，切 window 後左邊收不到。改由 tmux hook 通知：

- 啟用的 nvim 把 `v:servername` 存到所屬 pane 的 `@seaglass`（disable 時清掉），並在 tmux 全域 option `@seaglass_sync` 登記同步指令：`tmux list-panes -a -F '#{@seaglass}'` 逐一用 `nvim --server <addr> --remote-expr` 呼叫 `require("seaglass").sync()`。指令只含 nvim 絕對路徑與模組名，不含套件路徑。
- `sync()` 自己問 tmux：pane 可見（window 作用中、session 有 client、沒被同 window 的放大 pane 蓋住）才有圖；不可見就直接寫 client tty 刪圖，看得到而且被收過就重送，位置變了先刪再用新位置重送（swap-pane）。FocusLost／FocusGained 也走同一個函式。
- tmux.conf 加 `session-window-changed`、`client-session-changed`、`window-layout-changed` 三個 hook，內容是 `if -F "#{@seaglass_sync}" "run-shell -b \"#{@seaglass_sync}\""`：沒裝套件時 option 為空，hook 不做事；沒事件時沒有常駐成本。實測 `swap-pane` 會觸發 `window-layout-changed`，`after-swap-pane` 不是合法 hook 名稱。

## ADR

### ADR-1：用 kitty graphics 的低 z placement 加事件重送

- 決策：圖放在 `z=-1073741825`，只在清屏類事件後整段重送。
- 原因：2026-11-27 截圖實測，這是唯一能讓 cell 背景蓋在圖上、捲動又不需要處理的做法。

### ADR-2：用 `magick` 預先合成不透明圖

- 決策：縮放、模糊、透明度全部交給 `magick`，以主題底色合成成不透明 PNG。
- 原因：kitty protocol 沒有透明度參數；不透明圖也避免和 Ghostty 自己的背景圖疊加。`magick` 是必要依賴，缺少時依 R9 停用。

### ADR-3：第一版就支援 tmux

- 決策：tmux 與直接開都在 v0.1.0 範圍內。
- 原因：Miyago 兩種情境都常用（2026-11-27 確認）。

## Phase 計畫

### Phase 1：直接在 Ghostty／kitty 跑

- R1 到 R6、R8 到 R11。
- 驗收：headless 單元測試全過；在獨立 Ghostty 視窗截圖確認啟動、捲動、vsplit、resize、`:mode`、`<C-l>`、換 colorscheme、toggle 關閉還原主題、Visual 與 float 蓋在圖上。

### Phase 2：tmux

- R7，以及 tmux 下的 R8（多個 pane 各一個 nvim）。
- 驗收：在 tmux 裡截圖確認 pane 分割時圖貼齊 pane、切 tmux window 不殘留、回來會重送、啟動不漏圖。

### Phase 3：dotfile 整合與發布準備（完成 2026-11-27）

- R12：執行中調整 `opacity` 與 `blur` 的指令。
- `~/dotfile/config/nvim/lua/plugins.lua` 加 `miyago9267/seaglass.nvim`（`dev = true`），圖用 `~/.warp/themes/Monika.png`。
- `<F1>`、`<leader>ub`、`:ToggleTransparency` 改成切換 seaglass，移除舊的 `toggle_transparency`。
- README、`doc/seaglass.txt`、LICENSE（MIT）。
- 兩個 repo 各自在本機提交；建立 GitHub repo 與推送另外確認。

## Risks

| 風險 | 影響 | 緩解 |
|------|------|------|
| nvim server 拿不到 tty 像素大小 | cover 裁切比例錯 | 依 Rabbit Holes 第 5 點逐層退回 |
| Ghostty 限制 `t=f` 可讀的路徑 | 快取目錄的圖讀不到 | Phase 1 先驗證；不行就改放 `$TMPDIR` |
| 其他清屏操作（例如 `:terminal` 回來）沒涵蓋 | 圖消失到下一次事件 | Phase 1 截圖時順便測，必要時補事件 |
| 重送時閃爍 | 視覺干擾 | 截圖抓不到幀間狀態，交給 Miyago 實際使用回饋 |
| tmux 切 pane／window 時序 | 圖殘留或漏送 | 依賴 `focus-events on`（已開），Phase 2 實測 |
