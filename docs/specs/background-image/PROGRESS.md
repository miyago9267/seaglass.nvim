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

> Status: not-started

- 目標：R7，以及 tmux 下的 R8。

## Phase 3: dotfile 整合與發布準備

> Status: not-started

- 目標：dotfile 整合、README、`doc/seaglass.txt`、LICENSE。

---

## Completed Phases

<!-- Phase 完成後用 spec-archive.sh phase <slug> 將 phase block 搬到 archive/ -->
