---
spec: background-image
batch: 1
created: 2026-11-27
---

# Tasks: seaglass.nvim 背景圖（Phase 1）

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
- [ ] 文件更新（README、`doc/seaglass.txt` 屬 Phase 3）

## 備註

Phase 2（R7 tmux）與 Phase 3（dotfile 整合、文件、LICENSE）未開始。
