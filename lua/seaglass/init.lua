-- seaglass.nvim：用 kitty graphics protocol 在 nvim 裡墊一張背景圖。
local kitty = require("seaglass.kitty")
local image = require("seaglass.image")
local highlight = require("seaglass.highlight")
local tmux = require("seaglass.tmux")

local M = {}

local defaults = {
  image = nil,
  opacity = 0.2,
  blur = 0,
  dim = 0,
  fit = "cover",
  enabled = true,
  clear_groups = { "Normal", "NormalNC", "SignColumn", "EndOfBuffer", "FoldColumn" },
}

local state = {
  cfg = vim.deepcopy(defaults),
  enabled = false,
  cleared = false,
  sent = false,
  hidden = false,
  at = nil,
  bg = nil,
  gen = 0,
  warned = {},
  timer = nil,
}

local group = "seaglass"
local key_ns = vim.api.nvim_create_namespace("seaglass")

local function warn(msg)
  if not state.warned[msg] then
    state.warned[msg] = true
    vim.notify("seaglass: " .. msg, vim.log.levels.WARN)
  end
end

local function supported()
  if vim.fn.has("nvim-0.12") ~= 1 then
    warn("requires Neovim 0.12+ (nvim_ui_send); disabled")
    return false
  end
  return true
end

local function image_path()
  local p = state.cfg.image
  return p and vim.fn.fnamemodify(vim.fs.normalize(p), ":p") or nil
end

-- 環境檢查；回傳 nil 表示可用，否則是原因。health 也用同一份清單
M.checks = {
  { "ssh", function(env)
    if env.SSH_TTY or env.SSH_CONNECTION then
      return "SSH session: the terminal cannot read local image files"
    end
  end },
  { "tmux", function(env)
    if tmux.active(env) then
      local info = tmux.info()
      if not info then
        return "cannot query tmux"
      end
      if info.passthrough ~= "on" and info.passthrough ~= "all" then
        return "tmux `allow-passthrough` is off: add `set -g allow-passthrough on` to your tmux.conf"
      end
    end
  end },
  { "terminal", function(env)
    local info = tmux.active(env) and tmux.info()
    local term = ((info and info.term) or env.TERM or ""):lower()
    local prog = (env.TERM_PROGRAM or ""):lower()
    local ok = env.KITTY_WINDOW_ID or env.GHOSTTY_RESOURCES_DIR
      or prog == "ghostty" or prog == "wezterm" or term:find("kitty") or term:find("ghostty")
    if not ok then
      return "terminal does not look like it supports the kitty graphics protocol"
    end
  end },
  { "magick", function()
    if vim.fn.executable("magick") ~= 1 then
      return "`magick` (ImageMagick 7) not found in $PATH"
    end
  end },
  { "image", function()
    local p = image_path()
    if not p then
      return "`image` is not set"
    end
    if not vim.uv.fs_stat(p) then
      return "image not found: " .. p
    end
  end },
}

-- 回傳原因與檢查名稱；可用時什麼都不回傳
function M.check(env)
  for _, c in ipairs(M.checks) do
    local msg = c[2](env or vim.env)
    if msg then
      return msg, c[1]
    end
  end
end

-- 環境類失敗在自動啟用時靜默，設定類失敗照舊提示
local environment_checks = { ssh = true, terminal = true }

local function render()
  local cfg = state.cfg
  local w, h = image.grid_px()
  local cols, rows = vim.o.columns, vim.o.lines
  state.gen = state.gen + 1
  local gen = state.gen
  image.generate({
    src = image_path(), w = w, h = h, opacity = cfg.opacity, blur = cfg.blur, dim = cfg.dim, fit = cfg.fit, bg = state.bg,
  }, function(path, err)
    if gen ~= state.gen or not state.enabled then
      return
    end
    if not path then
      return warn(err)
    end
    if not state.cleared then
      highlight.clear(cfg.clear_groups)
      state.cleared = true
    end
    local row, col = kitty.origin()
    kitty.send(kitty.transmit(kitty.image_id(), path, cols, rows, row, col))
    state.at = { row, col }
    state.sent = true
    state.hidden = false
  end)
end

-- 清屏類事件後稍等一下再重送，讓 nvim 先畫完
local function schedule_render(ms)
  state.timer:stop()
  state.timer:start(ms or 50, 0, vim.schedule_wrap(function()
    if state.enabled then
      render()
    end
  end))
end

local function on_colorscheme()
  state.bg = highlight.normal_bg()
  highlight.clear(state.cfg.clear_groups)
  state.cleared = true
  render()
end

-- 在 tmux 裡依 pane 現在看不看得到收圖或重送，位置變了也更新。
-- FocusLost/FocusGained 與 tmux hook（見 README）都走這裡。
-- 切走 window 時事件收到時 pane 通常已不可見，passthrough 會被丟掉，所以收圖直接寫 client tty
function M.sync()
  if not (state.enabled and tmux.active()) then
    return
  end
  local info = tmux.info()
  if not info then
    return
  end
  if not info.visible then
    if state.sent then
      if info.tty then
        kitty.send_tty(info.tty, kitty.delete(kitty.image_id(), true))
      else
        kitty.send(kitty.delete(kitty.image_id()))
      end
      state.sent = false
      state.hidden = true
    end
    return
  end
  local row, col = kitty.origin(info)
  if state.hidden then
    render()
  elseif state.sent and (state.at[1] ~= row or state.at[2] ~= col) then
    state.at = { row, col }
    kitty.send(kitty.delete(kitty.image_id()))
    render()
  end
end

local function attach()
  state.timer = vim.uv.new_timer()
  local aug = vim.api.nvim_create_augroup(group, { clear = true })
  vim.api.nvim_create_autocmd("ColorScheme", { group = aug, callback = on_colorscheme })
  vim.api.nvim_create_autocmd({ "VimResized", "VimResume" }, { group = aug, callback = function() schedule_render() end })
  vim.api.nvim_create_autocmd("CmdlineLeave", {
    group = aug,
    callback = function()
      if vim.fn.getcmdtype() == ":" then
        local line = vim.fn.getcmdline()
        if line:match("^%s*mod[e]?%s*$") or line:match("^%s*redr[a-z]*!%s*$") then
          schedule_render()
        end
      end
    end,
  })
  if tmux.active() then
    vim.api.nvim_create_autocmd("FocusLost", { group = aug, callback = M.sync })
    vim.api.nvim_create_autocmd("FocusGained", { group = aug, callback = M.sync })
  end
  vim.api.nvim_create_autocmd("VimLeavePre", { group = aug, callback = function() M.disable() end })
  local ctrl_l = vim.keycode("<C-l>")
  vim.on_key(function(k)
    if k == ctrl_l and vim.fn.mode():match("^[nvV\22]") then
      schedule_render()
    end
  end, key_ns)
end

local function detach()
  vim.api.nvim_create_augroup(group, { clear = true })
  vim.on_key(nil, key_ns)
  if state.timer then
    state.timer:stop()
    state.timer:close()
    state.timer = nil
  end
end

-- auto 為 true 表示 setup 自動啟用，此時環境類失敗不提示
function M.enable(auto)
  if state.enabled or not supported() then
    return
  end
  local problem, name = M.check()
  if problem then
    if auto and environment_checks[name] then
      return
    end
    return warn(problem)
  end
  state.enabled = true
  state.bg = highlight.normal_bg()
  attach()
  if tmux.active() then
    tmux.register()
  end
  render()
end

function M.disable()
  if not state.enabled then
    return
  end
  state.enabled = false
  state.gen = state.gen + 1
  detach()
  if tmux.active() then
    tmux.unregister()
  end
  if state.sent then
    kitty.send(kitty.delete(kitty.image_id()))
    state.sent = false
  end
  state.hidden = false
  if state.cleared then
    state.cleared = false
    highlight.restore()
  end
end

function M.toggle()
  if state.enabled then
    M.disable()
  else
    M.enable()
  end
end

function M.is_enabled()
  return state.enabled
end

function M.set_image(path)
  state.cfg.image = path
  if state.enabled then
    local problem = M.checks[5][2]()
    if problem then
      return warn(problem)
    end
    render()
  end
end

local function set_number(key, v, max)
  v = tonumber(v)
  if not v or v < 0 or v > max then
    return vim.notify(("seaglass: %s must be a number between 0 and %g"):format(key, max), vim.log.levels.WARN)
  end
  state.cfg[key] = v
  if state.enabled then
    render()
  end
end

-- 不帶參數回傳目前的圖濃度（0 到 1）；帶參數就調整並重新合成
function M.opacity(v)
  if v == nil then
    return state.cfg.opacity
  end
  set_number("opacity", v, 1)
end

-- 不帶參數回傳目前的模糊 sigma；帶參數（0 到 100）就調整並重新合成
function M.blur(v)
  if v == nil then
    return state.cfg.blur
  end
  set_number("blur", v, 100)
end

-- 不帶參數回傳目前的壓暗程度；帶參數（0 到 1）就調整並重新合成
function M.dim(v)
  if v == nil then
    return state.cfg.dim
  end
  set_number("dim", v, 1)
end

local function number_command(name)
  return function(arg)
    if arg == "" then
      vim.notify(("seaglass: %s = %s"):format(name, M[name]()))
    else
      M[name](arg)
    end
  end
end

local subcommands = {
  opacity = number_command("opacity"),
  blur = number_command("blur"),
  dim = number_command("dim"),
  enable = function() M.enable() end,
  disable = M.disable,
  toggle = M.toggle,
  image = function(arg)
    if arg == "" then
      return warn("usage: :Seaglass image <path>")
    end
    M.set_image(arg)
  end,
}

local function command(opts)
  local name, arg = opts.args:match("^(%S+)%s*(.-)%s*$")
  local fn = name and subcommands[name]
  if not fn then
    return warn("usage: :Seaglass enable|disable|toggle|image <path>|opacity [0-1]|blur [sigma]|dim [0-1]")
  end
  fn(arg)
end

local function complete(lead, line)
  if line:match("^%s*%S+%s+image%s") then
    return vim.fn.getcompletion(lead, "file")
  end
  if line:match("^%s*%S+%s+%S*$") then
    return vim.tbl_filter(function(s) return vim.startswith(s, lead) end, vim.tbl_keys(subcommands))
  end
  return {}
end

function M.setup(opts)
  if not supported() then
    return
  end
  M.disable()
  state.cfg = vim.tbl_deep_extend("force", defaults, opts or {})
  state.cfg.opacity = math.min(1, math.max(0, state.cfg.opacity))
  state.cfg.blur = math.max(0, state.cfg.blur)
  state.cfg.dim = math.min(1, math.max(0, state.cfg.dim))
  if state.cfg.fit ~= "cover" and state.cfg.fit ~= "contain" then
    state.cfg.fit = "cover"
  end
  state.warned = {}
  vim.api.nvim_create_user_command("Seaglass", command, { nargs = "+", complete = complete })
  if state.cfg.enabled then
    if vim.v.vim_did_enter == 1 then
      M.enable(true)
    else
      vim.api.nvim_create_autocmd("UIEnter", { once = true, callback = function() M.enable(true) end })
    end
  end
end

return M
