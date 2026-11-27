---
spec: background-image
created: 2026-11-27
---

# Progress: seaglass.nvim 背景圖

> Spec: `docs/specs/background-image/SPEC.md`

## Phase 1: 直接在 Ghostty／kitty 跑

> Status: completed（2026-11-27）

- 目標：R1 到 R6、R8 到 R11。
- Batch 1：`make test` 16 項全過；獨立 Ghostty 視窗截圖驗收通過。
- 風險驗證：
  - grid 像素大小：nvim server 的 fd 0/1/2 與 TUI 共用 tty，`ioctl(TIOCGWINSZ)` 直接拿得到像素（實測 1752x1086 px / 103x31）。`/dev/tty` 在 server 開不起來，也不需要；`CSI 16 t` 的回應不會進 `TermResponse`，沒用。ioctl 失敗才退回 cell 1:2。
  - `t=f` 路徑：Ghostty 讀得到 `~/.cache/nvim/seaglass/` 底下的檔案，不需要改放 `$TMPDIR`。
- 決策：
  - 環境偵測用 env（`KITTY_WINDOW_ID`、`GHOSTTY_RESOURCES_DIR`、`TERM_PROGRAM`、`TERM`），不送 `a=q` 查詢。
  - tmux 內偵測到只提示一次、不畫圖；`kitty.lua` 的 `wrap`、`origin` 是 Phase 2 的接點。
  - 清底色在第一張圖合成完成後才做，避免合成期間露出終端底色；ColorScheme 事件則立刻清。
  - `:Seaglass image` 只換圖，停用時不會自動啟用。
- 注意：Ghostty 視窗被遮住或不在前景時，截圖會是空白（不渲染），截圖前先把視窗拉到前景。

## Phase 2: tmux

> Status: completed（2026-11-27，commit 15c2115）

- 目標：R7，以及 tmux 下的 R8。
- 已知限制：非作用中 pane 切 window 收不到 FocusLost，由 Phase 3 的 tmux hook 解決。

## Phase 3: dotfile 整合與發布準備

> Status: completed（2026-11-27）

- 目標：R12、tmux hook、dotfile 整合、README、`doc/seaglass.txt`、LICENSE。
- `make test` 26 項全過（新增 R12、pane option 登記與清除、sync 可見性與位置、舊版 nvim 無動作）。
- 驗收（真實 nvim 設定、獨立 Ghostty 視窗，`tmux -L sgtest`）：啟動有背景、edge、nvim-tree 底色一致且無 `~`；`<F1>` 關閉回 edge、再按回來；`:Seaglass opacity 0.4`、`blur 8` 有明顯變化、`opacity` 顯示目前值；tmux 左 nvim 右 shell 游標在右，切 window 不殘留、切回來圖回來；`swap-pane` 後圖跟到新位置。
- 決策：
  - sync 機制見 SPEC Architecture「tmux 同步機制」。hook 掛在 `session-window-changed`、`client-session-changed`、`window-layout-changed`；`after-swap-pane` 不存在。
  - 版本檢查放在 `setup` 與 `enable`，舊版 nvim 只提示一次。
  - blur 上限 100，opacity 0 到 1。
- 已知限制：每次事件對每個 seaglass pane 啟動一個 `nvim --server` client；同步指令含 nvim 絕對路徑，升級 nvim 後要重開；dotfile 的 tmux 設定要自己 reload。

## Phase 4: dim

> Status: completed（2026-11-27）

- 目標：R13。Monika 圖平均亮度約 0.44、主題底色約 0.12，只調 opacity 會整片變亮，改成先壓暗圖再疊。
- 決策：`dim` 為 0 時不加任何 magick 參數、快取 key 不變，既有快取不失效；`dim` 大於 0 才把 `dim<值>` 接進 key。

---

## Completed Phases

<!-- Phase 完成後用 spec-archive.sh phase <slug> 將 phase block 搬到 archive/ -->

## Phase 5: performance and cache pruning

> Status: completed（2026-11-27）

- 量測（3179x1856，原圖 1280x720）：舊流程 blur 2 共 1.68 秒（resize/extent 0.48、blur 1.14、dim/alpha/flatten 0.34，其餘為 PNG 編碼），blur 40 共 0.74 秒。
- 新流程 blur 2 為 0.41 秒、blur 40 為 0.46 秒；正規化 RMSE 0.0007 與 0.00014；檔案 603KB 變 956KB、248KB 變 470KB。
- 決策：放大改用 triangle（比 Mitchell 快約 0.05 秒，模糊後看不出差別）；壓縮等級 1 比 3 快約 0.04 秒；raw 格式不採用（17.7MB，沒比較快）。原圖大小用 `magick identify` 取一次並依 mtime 記住，只在快取沒命中時跑。
- 快取清理：成功回呼之後才 `vim.schedule(prune)`，命中時 `fs_utime` 更新 mtime，保留 8 張為常數。
- 快取命中：同尺寸同設定的 key 與 Miyago 現有快取檔一致，只做 `fs_stat`，不跑 magick。
