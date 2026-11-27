# seaglass.nvim

VSCode-style background image for Neovim, drawn with the kitty graphics protocol. The image lives only inside nvim, with adjustable opacity and blur.

Status: early. Tested in Ghostty 1.4, directly and inside tmux 3.7.

- The image is placed under the cell backgrounds, so CursorLine, Visual, floats and the statusline stay on top of it.
- The image is composed by `magick` (scale, blur, optional dim, blend onto the theme's `Normal` background) into one opaque PNG, cached under `stdpath("cache")/seaglass/`. Composing runs asynchronously and takes about 0.4 s for a 3179x1856 grid from a 1280x720 source (blur 2). Only the 8 most recently used images are kept in the cache.
- `Normal`, `NormalNC`, `SignColumn`, `EndOfBuffer` and `FoldColumn` get their background cleared so the image shows through. Disabling restores the colorscheme.
- Resends after `VimResized`, `VimResume`, `:mode`, `:redraw!`, `<C-l>` and `ColorScheme`. Scrolling and splits need nothing.

## Requirements

- Neovim 0.12+ (uses `nvim_ui_send`). On older versions `setup` only prints a hint.
- Ghostty or kitty (any terminal with kitty graphics and `t=f` file transfer).
- ImageMagick 7 (`magick` in `$PATH`).
- Local sessions only: over SSH the terminal cannot read the image file.

## Install

```lua
{
  "miyago9267/seaglass.nvim",
  cond = vim.fn.has("nvim-0.12") == 1,
  opts = { image = "~/Pictures/bg.png" },
}
```

## Options

```lua
require("seaglass").setup({
  image = "~/Pictures/bg.png", -- required
  opacity = 0.2,               -- image strength, 0 to 1
  blur = 0,                    -- gaussian blur sigma (px), 0 to 100
  dim = 0,                     -- darken the image before blending, 0 to 1 (0 = off)
  fit = "cover",               -- "cover" | "contain"
  enabled = true,              -- enable right after setup
  clear_groups = { "Normal", "NormalNC", "SignColumn", "EndOfBuffer", "FoldColumn" },
})
```

## Commands

| Command | |
| --- | --- |
| `:Seaglass enable` / `disable` / `toggle` | show or remove the image |
| `:Seaglass image <path>` | switch image at runtime |
| `:Seaglass opacity [0-1]` | set opacity; without a value, show the current one |
| `:Seaglass blur [sigma]` | set blur; without a value, show the current one |
| `:Seaglass dim [0-1]` | set dim; without a value, show the current one |

Lua: `require("seaglass").enable() / disable() / toggle() / set_image(path) / opacity([v]) / blur([v]) / dim([v]) / is_enabled()`.

`:checkhealth seaglass` lists every requirement.

## tmux

Needs `allow-passthrough` and `focus-events`:

```tmux
set -g allow-passthrough on
set -g focus-events on
```

Switching tmux windows does not tell an nvim in a pane that is not active, so its image would stay on screen. Add these hooks, which ask every seaglass nvim to hide or resend its image (and follow the pane when it moves, e.g. `swap-pane`):

```tmux
set-hook -g session-window-changed 'if -F "#{@seaglass_sync}" "run-shell -b \"#{@seaglass_sync}\""'
set-hook -g client-session-changed 'if -F "#{@seaglass_sync}" "run-shell -b \"#{@seaglass_sync}\""'
set-hook -g window-layout-changed 'if -F "#{@seaglass_sync}" "run-shell -b \"#{@seaglass_sync}\""'
```

How it works: each enabled nvim stores its server address in the pane option `@seaglass` and registers a sync command in the global option `@seaglass_sync`. The command contains no plugin path. If the plugin is not installed or no nvim is running, the option is empty and `if -F` skips it. Nothing runs between events.

## Known limitations

- Hooks start one `nvim --server` client per seaglass pane on each event, so dragging a pane border fires them repeatedly.
- The sync command stores the absolute path of the nvim binary; after upgrading nvim, restart running instances.
- A crashed nvim leaves `@seaglass` on its pane until the pane closes or another seaglass nvim starts there. The hook ignores it.
- No per-split images, slideshow, URLs, GIFs, sixel/iTerm2 protocols, Neovide.

## Tests

```
make test
```

## License

MIT
