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

function M.check(env)
  for _, c in ipairs(M.checks) do
    local msg = c[2](env or vim.env)
    if msg then
      return msg
    end
  end
end

local function render()
  local cfg = state.cfg
  local w, h = image.grid_px()
  local cols, rows = vim.o.columns, vim.o.lines
  state.gen = state.gen + 1
  local gen = state.gen
  image.generate({
    src = image_path(), w = w, h = h, opacity = cfg.opacity, blur = cfg.blur, fit = cfg.fit, bg = state.bg,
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
    kitty.send(kitty.transmit(kitty.image_id(), path, cols, rows))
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

-- 切走 tmux window 時圖會殘留在終端上，所以收掉；同一個 window 內換 pane，圖還看得到，不收。
-- 收到事件時 pane 通常已不可見，passthrough 會被丟掉，所以直接寫 client tty
local function on_focus_lost()
  local info = tmux.info()
  if state.sent and not (info and info.window_active) then
    if info and info.tty then
      kitty.send_tty(info.tty, kitty.delete(kitty.image_id(), true))
    else
      kitty.send(kitty.delete(kitty.image_id()))
    end
    state.sent = false
    state.hidden = true
  end
end

local function on_focus_gained()
  if state.hidden then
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
    vim.api.nvim_create_autocmd("FocusLost", { group = aug, callback = on_focus_lost })
    vim.api.nvim_create_autocmd("FocusGained", { group = aug, callback = on_focus_gained })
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

function M.enable()
  if state.enabled then
    return
  end
  local problem = M.check()
  if problem then
    return warn(problem)
  end
  state.enabled = true
  state.bg = highlight.normal_bg()
  attach()
  render()
end

function M.disable()
  if not state.enabled then
    return
  end
  state.enabled = false
  state.gen = state.gen + 1
  detach()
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

local subcommands = {
  enable = M.enable,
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
    return warn("usage: :Seaglass enable|disable|toggle|image <path>")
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
  M.disable()
  state.cfg = vim.tbl_deep_extend("force", defaults, opts or {})
  state.cfg.opacity = math.min(1, math.max(0, state.cfg.opacity))
  state.cfg.blur = math.max(0, state.cfg.blur)
  if state.cfg.fit ~= "cover" and state.cfg.fit ~= "contain" then
    state.cfg.fit = "cover"
  end
  state.warned = {}
  vim.api.nvim_create_user_command("Seaglass", command, { nargs = "+", complete = complete })
  if state.cfg.enabled then
    if vim.v.vim_did_enter == 1 then
      M.enable()
    else
      vim.api.nvim_create_autocmd("UIEnter", { once = true, callback = function() M.enable() end })
    end
  end
end

return M
