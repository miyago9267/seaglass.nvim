-- 背景圖合成：grid 像素大小、快取 key、magick 指令組裝與非同步執行。
local tmux = require("seaglass.tmux")
local M = {}

function M.cache_dir()
  return vim.fn.stdpath("cache") .. "/seaglass"
end

-- grid 像素大小：先問 tty（server 的 fd 0/1/2 與 TUI 同一個 tty）；tmux 的 pty 沒有像素值時用 tmux 的
-- client cell 大小換算；都拿不到就假設 cell 寬高比 1:2
function M.grid_px()
  local cols, rows = vim.o.columns, vim.o.lines
  local ok, ffi = pcall(require, "ffi")
  if ok then
    pcall(ffi.cdef, [[
      struct sg_winsize { unsigned short row, col, xpx, ypx; };
      int ioctl(int fd, unsigned long req, ...);
    ]])
    local req = vim.fn.has("mac") == 1 and 0x40087468 or 0x5413
    for fd = 0, 2 do
      local ws = ffi.new("struct sg_winsize")
      if ffi.C.ioctl(fd, req, ws) == 0 and ws.xpx > 0 and ws.ypx > 0 and ws.col > 0 and ws.row > 0 then
        return math.floor(ws.xpx / ws.col * cols), math.floor(ws.ypx / ws.row * rows), "ioctl"
      end
    end
  end
  local info = tmux.active() and tmux.info()
  if info and info.cell_w and info.cell_h and info.cell_w > 0 and info.cell_h > 0 then
    return cols * info.cell_w, rows * info.cell_h, "tmux"
  end
  return cols * 10, rows * 20, "fallback"
end

-- t = { src, w, h, opacity, blur, fit, bg, dim }；dim 為 0 或 nil 時 key 與舊版相同
function M.cache_key(t)
  local st = vim.uv.fs_stat(t.src)
  local mtime = st and (st.mtime.sec .. "." .. st.mtime.nsec) or "0"
  local parts = { t.src, mtime, t.w, t.h, t.opacity, t.blur, t.fit, t.bg }
  if (t.dim or 0) > 0 then
    parts[#parts + 1] = "dim" .. t.dim
  end
  local raw = table.concat(parts, "|")
  return vim.fn.sha256(raw):sub(1, 24)
end

function M.cache_path(t)
  return M.cache_dir() .. "/" .. M.cache_key(t) .. ".png"
end

-- 縮放置中到 w x h，模糊，dim 先把 RGB 乘上 (1 - dim) 壓暗，再以 opacity 合成到 bg 上，輸出不透明 PNG。
-- 全部在 1/f 的尺寸上做完，最後才用 triangle 放大一次到 w x h：f 取大模糊 blur/4 與原圖放大倍率（需 t.sw、t.sh）
-- 的較大者，sigma 同步除以 f。PNG 用壓縮等級 1，編碼時間少一半以上，檔案約大 1.5 倍。
function M.magick_args(t, out)
  local f = math.max(1, t.blur / 4)
  if t.sw and t.sh then
    local pick = t.fit == "contain" and math.min or math.max
    f = math.max(f, pick(t.w / t.sw, t.h / t.sh))
  end
  local size = t.w .. "x" .. t.h
  local small = math.floor(t.w / f) .. "x" .. math.floor(t.h / f)
  local args = { "magick", t.src .. "[0]", "-resize", small .. (t.fit == "contain" and "" or "^") }
  vim.list_extend(args, { "-background", "none", "-gravity", "center", "-extent", small })
  if t.blur > 0 then
    vim.list_extend(args, { "-blur", "0x" .. t.blur / f })
  end
  if (t.dim or 0) > 0 then
    vim.list_extend(args, { "-channel", "RGB", "-evaluate", "multiply", tostring(1 - t.dim), "+channel" })
  end
  vim.list_extend(args, { "-alpha", "set", "-channel", "A", "-evaluate", "multiply", tostring(t.opacity), "+channel" })
  vim.list_extend(args, { "-background", t.bg, "-flatten", "-alpha", "off" })
  if f > 1 then
    vim.list_extend(args, { "-filter", "triangle", "-resize", size .. "!" })
  end
  vim.list_extend(args, { "-define", "png:compression-level=1", "PNG24:" .. out })
  return args
end

local size_cache = {}

-- 原圖像素大小，依路徑與 mtime 記住；identify 失敗回 nil，magick_args 就只看 blur
local function src_size(src)
  local st = vim.uv.fs_stat(src)
  local key = src .. "|" .. (st and (st.mtime.sec .. "." .. st.mtime.nsec) or "0")
  if size_cache[key] == nil then
    local ok, res = pcall(function()
      return vim.system({ "magick", "identify", "-format", "%w %h", src .. "[0]" }, { text = true }):wait()
    end)
    local w, h = (ok and res.code == 0 and res.stdout or ""):match("^(%d+) (%d+)")
    size_cache[key] = w and { tonumber(w), tonumber(h) } or false
  end
  return size_cache[key] or nil
end

local KEEP = 8

-- 只留最近使用（mtime 最新）的 KEEP 張 *.png，其餘刪掉；.tmp 與其他檔案不碰，刪失敗就略過
function M.prune()
  local dir = M.cache_dir()
  local handle = vim.uv.fs_scandir(dir)
  if not handle then
    return
  end
  local files = {}
  while true do
    local name, kind = vim.uv.fs_scandir_next(handle)
    if not name then
      break
    end
    if kind == "file" and name:match("%.png$") then
      local st = vim.uv.fs_stat(dir .. "/" .. name)
      if st then
        files[#files + 1] = { name = name, t = st.mtime.sec + st.mtime.nsec / 1e9 }
      end
    end
  end
  table.sort(files, function(a, b) return a.t > b.t end)
  for i = KEEP + 1, #files do
    vim.uv.fs_unlink(dir .. "/" .. files[i].name)
  end
end

-- 有快取就同步回呼；否則非同步跑 magick。cb(path) 或 cb(nil, err)
function M.generate(t, cb)
  local out = M.cache_path(t)
  if vim.uv.fs_stat(out) then
    local now = os.time()
    vim.uv.fs_utime(out, now, now)
    return cb(out)
  end
  vim.fn.mkdir(M.cache_dir(), "p")
  local tmp = out .. ".tmp"
  local sz = src_size(t.src)
  if sz then
    t = vim.tbl_extend("force", t, { sw = sz[1], sh = sz[2] })
  end
  local ok, err = pcall(vim.system, M.magick_args(t, tmp), { text = true }, vim.schedule_wrap(function(res)
    if res.code ~= 0 then
      vim.uv.fs_unlink(tmp)
      return cb(nil, "magick failed: " .. vim.trim(res.stderr or ""))
    end
    vim.uv.fs_rename(tmp, out)
    cb(out)
    vim.schedule(M.prune)
  end))
  if not ok then
    cb(nil, "magick failed: " .. tostring(err))
  end
end

return M
