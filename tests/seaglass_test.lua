local T = dofile("tests/helper.lua")
local kitty = require("seaglass.kitty")
local image = require("seaglass.image")
local highlight = require("seaglass.highlight")
local sg = require("seaglass")
local tmux = require("seaglass.tmux")

local tmp = vim.fn.tempname()
vim.fn.mkdir(tmp, "p")
local src = tmp .. "/src.png"
vim.system({ "magick", "-size", "80x40", "gradient:red-blue", src }):wait()
vim.fn.setenv("XDG_CACHE_HOME", tmp .. "/cache")

local base = { src = src, w = 100, h = 60, opacity = 0.3, blur = 0, fit = "cover", bg = "#101010" }
local function with(t) return vim.tbl_extend("force", base, t) end

-- 讓 check 通過的假環境
local function fake_env()
  vim.env.KITTY_WINDOW_ID = "1"
  vim.env.TMUX, vim.env.SSH_TTY, vim.env.SSH_CONNECTION = nil, nil, nil
end

-- 攔截 kitty.send 與 vim.notify
local sent, notes = {}, {}
kitty.send = function(seq) sent[#sent + 1] = seq end
vim.notify = function(msg) notes[#notes + 1] = msg end
local function reset() sent, notes = {}, {} end

-- 假 tmux：o 蓋過預設值；回傳 calls 與可改的 o
local function fake_tmux(o)
  local f = vim.tbl_extend("force", {
    left = 0, top = 0, status = "on", pos = "bottom", pass = "on", cw = "", ch = "", term = "xterm-ghostty", active = "1", tty = "/dev/ttyfake", attached = "1", zoomed = "0", pane_active = "1",
  }, o or {})
  f.calls = {}
  tmux.run = function(args)
    f.calls[#f.calls + 1] = args
    if f.fail then return nil end
    if args[2] ~= "display-message" then return "" end
    return table.concat({ f.left, f.top, f.status, f.pos, f.pass, f.cw, f.ch, f.term, f.active, f.tty, f.attached, f.zoomed, f.pane_active }, "|")
  end
  vim.env.TMUX, vim.env.TMUX_PANE = "/tmp/tmux-1/sg,1,0", "%3"
  return f
end
local real_run = tmux.run
local function leave_tmux()
  tmux.run = real_run
  vim.env.TMUX, vim.env.TMUX_PANE = nil, nil
end
leave_tmux() -- 測試不受外層 tmux 影響
local function count(pat)
  local n = 0
  for _, s in ipairs(sent) do
    if s:find(pat, 1, true) then n = n + 1 end
  end
  return n
end

T.test("kitty: transmit sequence", function()
  T.eq(
    kitty.transmit(77, "/a/b.png", 120, 40),
    "\27[s\27[1;1H\27_Ga=T,t=f,f=100,i=77,p=1,c=120,r=40,z=-1073741825,C=1,q=2;" .. vim.base64.encode("/a/b.png") .. "\27\\\27[u"
  )
end)

T.test("kitty: delete sequence", function()
  T.eq(kitty.delete(77), "\27_Ga=d,d=I,i=77,q=2\27\\")
end)

T.test("kitty: image id differs per instance and stays in range", function()
  T.ok(kitty.image_id(1000) ~= kitty.image_id(1001), "ids collide")
  T.ok(kitty.image_id(99999999) >= 1 and kitty.image_id(99999999) <= 0xFFFFFF, "out of range")
end)

T.test("image: cache key changes with every input", function()
  local k = image.cache_key(base)
  T.eq(image.cache_key(vim.deepcopy(base)), k, "stable")
  for field, v in pairs({ w = 101, h = 61, opacity = 0.4, blur = 2, fit = "contain", bg = "#202020" }) do
    T.ok(image.cache_key(with({ [field] = v })) ~= k, field)
  end
  local copy = tmp .. "/copy.png"
  vim.uv.fs_copyfile(src, copy)
  T.ok(image.cache_key(with({ dim = 0.6 })) ~= k, "dim")
  T.eq(image.cache_key(with({ dim = 0 })), k, "dim 0 keeps the old key")
  T.ok(image.cache_key(with({ src = copy })) ~= k, "src")
  vim.uv.fs_utime(src, 1000, 1000)
  T.ok(image.cache_key(base) ~= k, "mtime")
end)

T.test("image: magick args for cover, contain, blur, opacity, bg", function()
  local a = image.magick_args(base, "/o.png")
  T.eq(a[1], "magick")
  T.eq(a[2], src .. "[0]")
  T.eq({ a[3], a[4] }, { "-resize", "100x60^" })
  T.ok(vim.tbl_contains(a, "100x60"), "extent")
  T.ok(not vim.tbl_contains(a, "-blur"), "no blur by default")
  T.eq(a[#a], "PNG24:/o.png")
  T.ok(vim.deep_equal(vim.list_slice(a, #a - 6, #a - 3), { "#101010", "-flatten", "-alpha", "off" }), "bg flatten")
  T.ok(vim.tbl_contains(a, "0.3"), "opacity")
  local c = image.magick_args(with({ fit = "contain", blur = 2 }), "/o.png")
  T.eq({ c[3], c[4] }, { "-resize", "100x60" })
  local i = vim.fn.index(c, "-blur")
  T.eq(c[i + 2], "0x2")
  T.ok(not vim.tbl_contains(c, "100x60!"), "small blur keeps original size")
end)

T.test("image: dim multiplies RGB only, before the alpha step; dim 0 adds nothing", function()
  local a = image.magick_args(base, "/o.png")
  T.ok(not vim.tbl_contains(a, "RGB"), "dim 0: no RGB step")
  T.eq(a, image.magick_args(with({ dim = 0 }), "/o.png"), "dim 0 equals unset")
  local d = image.magick_args(with({ dim = 0.6 }), "/o.png")
  local i = vim.fn.index(d, "RGB")
  T.ok(i >= 0, "RGB step")
  T.eq(vim.list_slice(d, i, i + 4), { "-channel", "RGB", "-evaluate", "multiply", "0.4" }, "multiply by 1 - dim")
  T.eq(d[i + 5], "+channel")
  T.ok(vim.fn.index(d, "-alpha") > i, "before -alpha set")
end)

T.test("image: large blur shrinks, blurs with scaled sigma, flattens small, then enlarges once at the end", function()
  local a = image.magick_args(with({ blur = 40 }), "/o.png")
  T.eq({ a[3], a[4] }, { "-resize", "10x6^" })
  T.ok(vim.tbl_contains(a, "10x6"), "shrunk extent")
  local i = vim.fn.index(a, "-blur")
  T.eq({ a[i + 2], a[i + 3] }, { "0x4", "-alpha" })
  T.eq(vim.list_slice(a, #a - 6, #a - 2), { "-filter", "triangle", "-resize", "100x60!", "-define" }, "enlarge last")
  T.ok(vim.fn.index(a, "100x60!") > vim.fn.index(a, "-flatten"), "enlarge after flatten")
  T.eq(#vim.tbl_filter(function(x) return x:find("!", 1, true) end, a), 1, "enlarge once")
end)

T.test("image: upscaled source is processed near its own size, sigma scaled by the same factor", function()
  local t = with({ w = 3000, h = 1800, blur = 2, sw = 1000, sh = 600 })
  local a = image.magick_args(t, "/o.png")
  T.eq({ a[3], a[4] }, { "-resize", "1000x600^" })
  local i = vim.fn.index(a, "-blur")
  T.eq(a[i + 2], "0x0.66666666666667")
  T.ok(vim.tbl_contains(a, "3000x1800!"), "enlarge to target")
  T.eq(image.magick_args(with({ w = 3000, h = 1800, blur = 2 }), "/o.png")[4], "3000x1800^", "unknown source size keeps old behavior")
  local c = image.magick_args(with({ w = 3000, h = 1800, blur = 2, sw = 1000, sh = 300, fit = "contain" }), "/o.png")
  T.eq(c[4], "1000x600", "contain uses the smaller scale")
  local down = image.magick_args(with({ w = 500, h = 300, blur = 2, sw = 1000, sh = 600 }), "/o.png")
  T.ok(not vim.tbl_contains(down, "-filter"), "downscale never enlarges")
end)

T.test("image: PNG uses fast compression", function()
  local a = image.magick_args(base, "/o.png")
  T.eq(vim.list_slice(a, #a - 2, #a - 1), { "-define", "png:compression-level=1" })
end)

T.test("image: prune keeps the 8 most recently used PNGs and leaves other files alone", function()
  local dir = image.cache_dir()
  vim.fn.mkdir(dir, "p")
  for i = 1, 11 do
    local f = string.format("%s/prune%02d.png", dir, i)
    vim.fn.writefile({ "x" }, f)
    vim.uv.fs_utime(f, 5000 + i, 5000 + i)
  end
  vim.fn.writefile({ "x" }, dir .. "/prune00.png.tmp")
  vim.uv.fs_utime(dir .. "/prune00.png.tmp", 1, 1)
  image.prune()
  for i = 1, 3 do T.ok(not vim.uv.fs_stat(string.format("%s/prune%02d.png", dir, i)), "old removed " .. i) end
  for i = 4, 11 do T.ok(vim.uv.fs_stat(string.format("%s/prune%02d.png", dir, i)), "kept " .. i) end
  T.ok(vim.uv.fs_stat(dir .. "/prune00.png.tmp"), "tmp untouched")
  for _, f in ipairs(vim.fn.glob(dir .. "/prune*", false, true)) do vim.uv.fs_unlink(f) end
end)

T.test("image: cache hit refreshes mtime so it counts as recently used", function()
  local t = with({ opacity = 0.55 })
  image.generate(t, function() end)
  local out = image.cache_path(t)
  T.wait(function() return vim.uv.fs_stat(out) end)
  vim.uv.fs_utime(out, 1000, 1000)
  local got
  image.generate(t, function(p) got = p end)
  T.eq(got, out)
  T.ok(vim.uv.fs_stat(out).mtime.sec > 1000, "mtime refreshed")
end)

T.test("image: successful generate prunes old entries after the callback", function()
  local dir = image.cache_dir()
  for i = 1, 9 do
    local f = string.format("%s/old%02d.png", dir, i)
    vim.fn.writefile({ "x" }, f)
    vim.uv.fs_utime(f, 100 + i, 100 + i)
  end
  local t = with({ opacity = 0.77 })
  local out, called_before_prune
  image.generate(t, function(p) out = p; called_before_prune = vim.uv.fs_stat(dir .. "/old01.png") ~= nil end)
  T.wait(function() return out end)
  T.ok(called_before_prune, "callback runs before cleanup")
  T.wait(function() return not vim.uv.fs_stat(dir .. "/old01.png") end)
  T.eq(#vim.fn.glob(dir .. "/*.png", false, true), 8)
  T.ok(vim.uv.fs_stat(out), "new image kept")
end)

T.test("image: grid_px is positive", function()
  local w, h = image.grid_px()
  T.ok(w > 0 and h > 0, "size")
end)

T.test("image: generate runs magick async, outputs opaque PNG, then hits cache", function()
  local out, err
  image.generate(base, function(p, e) out, err = p, e end)
  T.ok(out == nil, "must not block")
  T.wait(function() return out or err end)
  T.ok(out, err)
  local info = vim.system({ "magick", "identify", "-format", "%w %h %A", out }):wait().stdout
  T.ok(info == "100 60 False" or info == "100 60 Undefined", "opaque 100x60, got " .. info)
  local again
  image.generate(base, function(p) again = p end)
  T.eq(again, out, "sync cache hit")
end)

T.test("image: generate reports magick failure", function()
  local out, err
  local bad = tmp .. "/bad.png"
  vim.fn.writefile({ "not an image" }, bad)
  image.generate(with({ src = bad }), function(p, e) out, err = p, e end)
  T.wait(function() return out or err end)
  T.ok(out == nil and err:find("magick failed"), "error")
end)

T.test("highlight: clear removes bg only, restore brings it back", function()
  vim.cmd.colorscheme("habamax")
  local before = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
  T.ok(before.bg, "habamax has Normal bg")
  vim.api.nvim_set_hl(0, "NormalFloat", { bg = 0x222222 })
  highlight.clear({ "Normal", "EndOfBuffer" })
  local after = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
  T.eq(after.bg, nil, "bg cleared")
  T.eq(after.fg, before.fg, "fg kept")
  T.eq(vim.api.nvim_get_hl(0, { name = "NormalFloat", link = false }).bg, 0x222222, "float kept")
  highlight.restore()
  T.eq(vim.api.nvim_get_hl(0, { name = "Normal", link = false }).bg, before.bg, "restored")
  T.eq(highlight.normal_bg(), ("#%06x"):format(before.bg))
end)

T.test("highlight: normal_bg falls back by background when Normal has no bg", function()
  for bg, want in pairs({ light = "#ffffff", dark = "#000000" }) do
    vim.o.background = bg
    vim.api.nvim_set_hl(0, "Normal", { fg = 0x808080 })
    T.eq(highlight.normal_bg(), want, bg)
  end
end)

T.test("seaglass: unsupported environments are a no-op that warns once", function()
  local cases = {
    { function() vim.env.SSH_TTY = "/dev/pts/1" end, "SSH" },
    { function() fake_tmux({ pass = "off" }) end, "allow-passthrough" },
    { function() fake_tmux({ fail = true }) end, "tmux" },
    { function() vim.env.KITTY_WINDOW_ID, vim.env.GHOSTTY_RESOURCES_DIR = nil, nil
      vim.env.TERM, vim.env.TERM_PROGRAM = "xterm-256color", "Apple_Terminal" end, "terminal" },
    { function() vim.env.PATH = tmp .. "/nowhere" end, "magick" },
    { function() sg.setup({ image = tmp .. "/missing.png", enabled = false }) end, "not found" },
  }
  local path = vim.env.PATH
  local term, prog = vim.env.TERM, vim.env.TERM_PROGRAM
  for _, c in ipairs(cases) do
    fake_env()
    vim.env.PATH, vim.env.TERM, vim.env.TERM_PROGRAM = path, term, prog
    sg.setup({ image = src, enabled = false })
    c[1]()
    reset()
    vim.cmd.colorscheme("habamax")
    local bg = vim.api.nvim_get_hl(0, { name = "Normal", link = false }).bg
    sg.enable()
    sg.enable()
    T.eq(#sent, 0, c[2] .. ": nothing sent")
    T.eq(#notes, 1, c[2] .. ": warned once")
    T.ok(notes[1]:find(c[2], 1, true), c[2] .. ": message " .. notes[1])
    T.eq(sg.is_enabled(), false)
    T.eq(vim.api.nvim_get_hl(0, { name = "Normal", link = false }).bg, bg, c[2] .. ": theme untouched")
  end
  vim.env.PATH, vim.env.TERM, vim.env.TERM_PROGRAM = path, term, prog
  leave_tmux()
end)

T.test("seaglass: enable sends image, clears groups; toggle off deletes and restores theme", function()
  fake_env()
  vim.cmd.colorscheme("habamax")
  local theme_bg = vim.api.nvim_get_hl(0, { name = "Normal", link = false }).bg
  sg.setup({ image = src, enabled = false, opacity = 0.5 })
  reset()
  sg.toggle()
  T.ok(sg.is_enabled())
  T.wait(function() return count("a=T") == 1 end)
  T.eq(vim.api.nvim_get_hl(0, { name = "Normal", link = false }).bg, nil, "Normal cleared")
  T.ok(vim.api.nvim_get_hl(0, { name = "NormalFloat", link = false }).bg ~= nil, "NormalFloat kept")
  T.ok(sent[1]:find("i=" .. kitty.image_id(), 1, true), "image id")
  sg.toggle()
  T.eq(sg.is_enabled(), false)
  T.eq(count("a=d"), 1)
  T.eq(vim.api.nvim_get_hl(0, { name = "Normal", link = false }).bg, theme_bg, "theme restored")
  sg.toggle()
  T.wait(function() return count("a=T") == 2 end)
  sg.disable()
end)

T.test("seaglass: clear-screen events resend, scroll and split do not", function()
  fake_env()
  vim.cmd.colorscheme("habamax")
  sg.setup({ image = src, enabled = false })
  reset()
  sg.enable()
  T.wait(function() return count("a=T") == 1 end)
  vim.cmd("vsplit | split | normal! \5\4")
  vim.wait(150)
  T.eq(count("a=T"), 1, "no resend on split or scroll")
  vim.cmd("only")
  for i, ev in ipairs({ "VimResized", "VimResume" }) do
    vim.cmd("doautocmd " .. ev)
    T.wait(function() return count("a=T") == 1 + i end)
  end
  vim.api.nvim_feedkeys(":mode\r", "x", false)
  T.wait(function() return count("a=T") == 4 end)
  vim.api.nvim_feedkeys(":redraw!\r", "x", false)
  T.wait(function() return count("a=T") == 5 end)
  vim.api.nvim_feedkeys(vim.keycode("<C-l>"), "x", false)
  T.wait(function() return count("a=T") == 6 end)
  sg.disable()
end)

T.test("seaglass: ColorScheme recomposes with the new bg and clears again", function()
  fake_env()
  vim.cmd.colorscheme("habamax")
  sg.setup({ image = src, enabled = false })
  sg.enable()
  T.wait(function() return vim.api.nvim_get_hl(0, { name = "Normal", link = false }).bg == nil end)
  reset()
  vim.cmd.colorscheme("default")
  T.eq(vim.api.nvim_get_hl(0, { name = "Normal", link = false }).bg, nil, "cleared immediately")
  T.wait(function() return count("a=T") == 1 end)
  sg.disable()
  T.eq(vim.g.colors_name, "default")
end)

T.test("seaglass: setting a new image re-renders while enabled", function()
  fake_env()
  local other = tmp .. "/other.png"
  vim.system({ "magick", "-size", "50x50", "xc:green", other }):wait()
  sg.setup({ image = src, enabled = false })
  sg.enable()
  T.wait(function() return #sent >= 1 end)
  local function path_of(seq) return vim.base64.decode(seq:match(";([^\27]+)\27\\")) end
  local first = path_of(sent[1])
  reset()
  vim.cmd("Seaglass image " .. other)
  T.wait(function() return count("a=T") == 1 end)
  local second = path_of(sent[1])
  T.ok(second ~= first and vim.uv.fs_stat(second), "new composite sent")
  sg.disable()
end)

T.test("seaglass: :Seaglass completion and bad subcommand", function()
  sg.setup({ image = src, enabled = false })
  T.eq(vim.fn.getcompletion("Seaglass t", "cmdline"), { "toggle" })
  reset()
  vim.cmd("Seaglass bogus")
  T.eq(#notes, 1)
end)

T.test("tmux: wrap doubles every ESC; untouched outside tmux", function()
  leave_tmux()
  T.eq(kitty.wrap("\27_Gx\27\\"), "\27_Gx\27\\")
  fake_tmux()
  T.eq(kitty.wrap("\27_Gx\27\\"), "\27Ptmux;\27\27_Gx\27\27\\\27\\")
  leave_tmux()
end)

T.test("tmux: origin adds pane offset and status lines above", function()
  leave_tmux()
  T.eq({ kitty.origin() }, { 1, 1 }, "outside tmux")
  local f = fake_tmux({ left = 10, top = 5 })
  T.eq({ kitty.origin() }, { 6, 11 }, "status at bottom")
  f.pos = "top"
  T.eq({ kitty.origin() }, { 7, 11 }, "status on top")
  f.status = "2"
  T.eq({ kitty.origin() }, { 8, 11 }, "two status lines on top")
  f.status = "off"
  T.eq({ kitty.origin() }, { 6, 11 }, "status off")
  T.eq(f.calls[1][#f.calls[1] - 1], "%3", "queries own pane")
  leave_tmux()
end)

T.test("tmux: transmit is wrapped and positioned", function()
  fake_tmux({ left = 4, top = 2 })
  local seq = kitty.transmit(7, "/a.png", 50, 20)
  T.ok(vim.startswith(seq, "\27Ptmux;") and vim.endswith(seq, "\27\\"), "wrapped")
  T.ok(seq:find("\27\27[3;5H", 1, true), "position")
  T.ok(seq:find("\27\27_Ga=T", 1, true), "doubled ESC")
  T.ok(vim.startswith(kitty.delete(7), "\27Ptmux;"), "delete wrapped")
  leave_tmux()
end)

T.test("tmux: grid_px falls back to tmux client cell size when the pty has no pixels", function()
  fake_tmux({ cw = "9", ch = "18" })
  local w, h, source = image.grid_px()
  if source ~= "ioctl" then
    T.eq({ w, h, source }, { vim.o.columns * 9, vim.o.lines * 18, "tmux" })
  end
  leave_tmux()
end)

T.test("tmux: allow-passthrough all is accepted, terminal comes from client_termname", function()
  fake_env()
  fake_tmux({ pass = "all" })
  vim.env.TERM, vim.env.TERM_PROGRAM, vim.env.KITTY_WINDOW_ID = "tmux-256color", "tmux", nil
  sg.setup({ image = src, enabled = false })
  T.eq(sg.check(), nil)
  fake_tmux({ term = "xterm-256color" })
  T.ok(sg.check():find("terminal", 1, true), "plain xterm is rejected")
  leave_tmux()
end)

T.test("tmux: FocusLost on a hidden window deletes, FocusGained resends; same-window pane switch keeps image", function()
  fake_env()
  local f = fake_tmux()
  vim.cmd.colorscheme("habamax")
  sg.setup({ image = src, enabled = false })
  reset()
  sg.enable()
  T.wait(function() return count("a=T") == 1 end)
  vim.cmd("doautocmd FocusLost")
  T.eq(count("a=d"), 0, "pane switch within the window keeps the image")
  f.active = "0"
  local direct = {}
  kitty.send_tty = function(tty, seq) direct[#direct + 1] = { tty, seq } end
  vim.cmd("doautocmd FocusLost")
  T.eq(count("a=d"), 0, "not through passthrough")
  T.eq(direct, { { "/dev/ttyfake", kitty.delete(kitty.image_id(), true) } }, "window switch deletes via client tty")
  T.ok(not direct[1][2]:find("tmux", 1, true), "raw sequence")
  vim.cmd("doautocmd FocusLost")
  T.eq(#direct, 1, "no double delete")
  f.active = "1"
  vim.cmd("doautocmd FocusGained")
  T.wait(function() return count("a=T") == 2 end)
  vim.cmd("doautocmd FocusGained")
  vim.wait(100)
  T.eq(count("a=T"), 2, "gain without prior loss does nothing")
  sg.disable()
  leave_tmux()
end)

local function path_of(seq) return vim.base64.decode(seq:match(";([^\27]+)\27\\")) end

T.test("seaglass: opacity and blur change at runtime, re-render, and report the current value", function()
  fake_env()
  sg.setup({ image = src, enabled = false, opacity = 0.2, blur = 0 })
  reset()
  sg.enable()
  T.wait(function() return count("a=T") == 1 end)
  local first = path_of(sent[1])
  reset()
  vim.cmd("Seaglass opacity 0.4")
  T.wait(function() return count("a=T") == 1 end)
  T.eq(sg.opacity(), 0.4)
  local second = path_of(sent[1])
  T.ok(second ~= first, "new composite for opacity")
  reset()
  vim.cmd("Seaglass blur 8")
  T.wait(function() return count("a=T") == 1 end)
  T.eq(sg.blur(), 8)
  T.ok(path_of(sent[1]) ~= second, "new composite for blur")
  reset()
  vim.cmd("Seaglass opacity")
  vim.cmd("Seaglass blur")
  T.eq(notes, { "seaglass: opacity = 0.4", "seaglass: blur = 8" })
  reset()
  for _, bad in ipairs({ "opacity 1.5", "opacity -1", "opacity abc", "blur -2", "blur x" }) do
    vim.cmd("Seaglass " .. bad)
  end
  vim.wait(100)
  T.eq(#notes, 5, "each bad value warns")
  T.eq(count("a=T"), 0, "bad values are ignored")
  T.eq({ sg.opacity(), sg.blur() }, { 0.4, 8 })
  sg.disable()
  reset()
  sg.opacity(0.9)
  vim.wait(100)
  T.eq({ sg.opacity(), count("a=T") }, { 0.9, 0 }, "disabled: value kept, nothing sent")
end)

T.test("seaglass: dim is clamped by setup, adjustable at runtime, re-renders and validates", function()
  fake_env()
  sg.setup({ image = src, enabled = false })
  T.eq(sg.dim(), 0, "default")
  sg.setup({ image = src, enabled = false, dim = 3 })
  T.eq(sg.dim(), 1, "clamped high")
  sg.setup({ image = src, enabled = false, dim = -1 })
  T.eq(sg.dim(), 0, "clamped low")
  sg.setup({ image = src, enabled = false, dim = 0.3 })
  reset()
  sg.enable()
  T.wait(function() return count("a=T") == 1 end)
  local first = path_of(sent[1])
  reset()
  vim.cmd("Seaglass dim 0.6")
  T.wait(function() return count("a=T") == 1 end)
  T.eq(sg.dim(), 0.6)
  T.ok(path_of(sent[1]) ~= first, "new composite for dim")
  reset()
  vim.cmd("Seaglass dim")
  T.eq(notes, { "seaglass: dim = 0.6" })
  reset()
  for _, bad in ipairs({ "dim 1.5", "dim -1", "dim abc" }) do
    vim.cmd("Seaglass " .. bad)
  end
  vim.wait(100)
  T.eq(#notes, 3, "each bad value warns")
  T.eq({ sg.dim(), count("a=T") }, { 0.6, 0 }, "bad values are ignored")
  reset()
  vim.cmd("Seaglass bogus")
  T.ok(notes[1]:find("dim [0-1]", 1, true), "usage mentions dim")
  T.ok(vim.tbl_contains(vim.fn.getcompletion("Seaglass di", "cmdline"), "dim"), "completion")
  sg.disable()
end)

T.test("tmux: enabled instance registers its server on the pane and a global sync command; disable clears", function()
  fake_env()
  local f = fake_tmux()
  sg.setup({ image = src, enabled = false })
  sg.enable()
  local function find(pred)
    for _, c in ipairs(f.calls) do if pred(c) then return c end end
  end
  local pane = find(function(c) return c[2] == "set-option" and c[3] == "-p" and c[#c - 1] == "@seaglass" end)
  T.ok(pane, "pane option set")
  T.eq(pane[#pane], vim.v.servername)
  T.eq(pane[5], "%3", "own pane")
  local glob = find(function(c) return c[2] == "set-option" and c[3] == "-g" and c[4] == "@seaglass_sync" end)
  T.ok(glob, "global sync command registered")
  T.ok(glob[5]:find("list-panes", 1, true) and glob[5]:find("@seaglass", 1, true), "iterates panes with @seaglass")
  T.ok(glob[5]:find(tmux.nvim_path(), 1, true) and glob[5]:find("sync()", 1, true), "calls this nvim's sync")
  T.ok(not glob[5]:find(T.root, 1, true), "no package path baked in")
  f.calls = {}
  sg.disable()
  local clear = find(function(c) return c[2] == "set-option" and c[3] == "-pu" end)
  T.ok(clear and clear[#clear] == "@seaglass", "pane option cleared")
  leave_tmux()
end)

T.test("tmux: sync hides when the pane is not visible, resends when visible again or moved", function()
  fake_env()
  local f = fake_tmux({ left = 0, top = 0 })
  local direct = {}
  kitty.send_tty = function(tty, seq) direct[#direct + 1] = { tty, seq } end
  vim.cmd.colorscheme("habamax")
  sg.setup({ image = src, enabled = false })
  reset()
  sg.enable()
  T.wait(function() return count("a=T") == 1 end)
  sg.sync()
  vim.wait(100)
  T.eq({ count("a=T"), count("a=d"), #direct }, { 1, 0, 0 }, "visible and unmoved: nothing")
  for _, hide in ipairs({ { active = "0" }, { attached = "0" }, { zoomed = "1", pane_active = "0" } }) do
    f.active, f.attached, f.zoomed, f.pane_active = "1", "1", "0", "1"
    sg.sync()
    vim.wait(50)
    T.eq(#direct, 0, "still visible")
    for k, v in pairs(hide) do f[k] = v end
    sg.sync()
    T.eq(#direct, 1, vim.inspect(hide) .. ": deleted via client tty")
    T.eq(direct[1][2], kitty.delete(kitty.image_id(), true))
    sg.sync()
    T.eq(#direct, 1, "no double delete")
    f.active, f.attached, f.zoomed, f.pane_active = "1", "1", "0", "1"
    reset()
    sg.sync()
    T.wait(function() return count("a=T") == 1 end)
    direct = {}
  end
  reset()
  f.left, f.top = 40, 3
  sg.sync()
  T.wait(function() return count("a=T") == 1 end)
  T.eq(count("a=d"), 1, "moved: old placement deleted first")
  T.ok(sent[#sent]:find("\27\27[4;41H", 1, true), "new position")
  reset()
  sg.sync()
  vim.wait(100)
  T.eq(#sent, 0, "unchanged after the move")
  sg.disable()
  reset()
  sg.sync()
  T.eq(#sent, 0, "disabled: no-op")
  leave_tmux()
  sg.sync()
  T.eq(#sent, 0, "outside tmux: no-op")
end)

T.test("seaglass: nvim older than 0.12 gets one hint and nothing else", function()
  fake_env()
  local real_has = vim.fn.has
  rawset(vim.fn, "has", function(f) if f == "nvim-0.12" then return 0 end return real_has(f) end)
  reset()
  local ok, err = pcall(function()
    sg.setup({ image = src })
    sg.setup({ image = src })
    sg.enable()
  end)
  rawset(vim.fn, "has", nil)
  T.ok(ok, tostring(err))
  vim.wait(100)
  T.eq(#sent, 0, "nothing sent")
  T.eq(sg.is_enabled(), false)
  T.eq(#notes, 1, "hinted once")
  T.ok(notes[1]:find("0.12", 1, true))
end)

T.test("seaglass: automatic enable is silent for environment failures, still warns for config ones", function()
  local path, term, prog = vim.env.PATH, vim.env.TERM, vim.env.TERM_PROGRAM
  local cases = {
    { "SSH", function() vim.env.SSH_TTY = "/dev/pts/1" end, 0 },
    { "terminal", function()
      vim.env.KITTY_WINDOW_ID, vim.env.GHOSTTY_RESOURCES_DIR = nil, nil
      vim.env.TERM, vim.env.TERM_PROGRAM = "xterm-256color", "Apple_Terminal"
    end, 0 },
    { "allow-passthrough", function() fake_tmux({ pass = "off" }) end, 1 },
    { "magick", function() vim.env.PATH = tmp .. "/nowhere" end, 1 },
    { "image", function() sg.setup({ image = tmp .. "/missing.png", enabled = false }) end, 1 },
  }
  for _, c in ipairs(cases) do
    fake_env()
    vim.env.PATH, vim.env.TERM, vim.env.TERM_PROGRAM = path, term, prog
    sg.setup({ image = src, enabled = false })
    c[2]()
    reset()
    sg.enable(true)
    T.eq(#notes, c[3], c[1] .. ": automatic notify count")
    T.eq(sg.is_enabled(), false)
    leave_tmux()
  end
  vim.env.PATH, vim.env.TERM, vim.env.TERM_PROGRAM = path, term, prog
end)

T.test("seaglass: explicit enable warns for environment failures too", function()
  fake_env()
  vim.env.SSH_TTY = "/dev/pts/1"
  sg.setup({ image = src, enabled = false })
  reset()
  sg.enable()
  T.eq(#notes, 1, "API enable warns")
  T.ok(notes[1]:find("SSH", 1, true))
  sg.setup({ image = src, enabled = false })
  reset()
  vim.cmd("Seaglass enable")
  T.eq(#notes, 1, "command enable warns")
  vim.env.SSH_TTY = nil
end)

T.test("tmux: sync command uses exepath nvim, falls back to progpath", function()
  fake_env()
  local f = fake_tmux()
  local real_exepath = vim.fn.exepath
  local function sync_cmd()
    for _, c in ipairs(f.calls) do
      if c[2] == "set-option" and c[3] == "-g" and c[4] == "@seaglass_sync" then return c[5] end
    end
  end
  rawset(vim.fn, "exepath", function(name) if name == "nvim" then return "/fake/bin/nvim" end return real_exepath(name) end)
  sg.setup({ image = src, enabled = false })
  sg.enable()
  T.ok(sync_cmd():find("/fake/bin/nvim", 1, true), "exepath used")
  sg.disable()
  rawset(vim.fn, "exepath", function() return "" end)
  f.calls = {}
  sg.enable()
  T.ok(sync_cmd():find(vim.v.progpath, 1, true), "progpath fallback")
  sg.disable()
  rawset(vim.fn, "exepath", real_exepath)
  leave_tmux()
end)

vim.fn.delete(tmp, "rf")
T.finish()
