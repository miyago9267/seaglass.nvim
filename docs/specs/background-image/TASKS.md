---
spec: background-image
batch: 1
created: 2026-11-27
---

# Tasks: seaglass.nvim 背景圖（Phase 1 到 3）

> Spec: `docs/specs/background-image/SPEC.md`
> Batch: 1

## 前置條件

- [x] 確認 spec 已獲 Miyago 核准
- [x] 確認相關依賴已就位（Ghostty 1.4.0、nvim 0.12.4、magick）

## 實作步驟

- [x] Step 1: 驗證風險：server 取得 grid 像素大小、Ghostty 讀 `stdpath("cache")` 的 `t=f`
- [x] Step 2: 失敗測試（序列、快取 key、magick 參數、highlight、toggle、no-op）
- [x] Step 3: `kitty.lua`、`image.lua`、`highlight.lua`
- [x] Step 4: `init.lua`（setup、autocmd、`:Seaglass`、Lua API）、`health.lua`
- [x] Step 5: 獨立 Ghostty 視窗逐項截圖驗收
- [x] Step 6: 本機提交

## 驗證

- [x] 所有步驟完成
- [x] 測試通過（`make test`，16 項）
- [x] 文件更新（README、`doc/seaglass.txt`、LICENSE）

## 備註

## Phase 3

- [x] R12：`:Seaglass opacity|blur`
- [x] tmux hook：`@seaglass`、`@seaglass_sync`、`sync()`
- [x] 舊版 nvim 無動作
- [x] README、`doc/seaglass.txt`、LICENSE
- [x] dotfile：plugins.lua、keymaps.lua、tmux hook
- [x] 驗收與本機提交（未推送）

## Phase 4

- [x] R13：`dim` 設定、`magick_args`、快取 key、`:Seaglass dim`、`dim()`
- [x] README、`doc/seaglass.txt`
- [x] dotfile：plugins.lua 改 opacity 0.25、dim 0.6

## Phase 5

- [x] R14：量基準、`magick_args` 縮放倍率納入原圖放大倍率、最後才放大、PNG 壓縮等級 1
- [x] R15：`image.prune()`（保留最近 8 張）、命中更新 mtime、測試
- [x] README、`doc/seaglass.txt`
