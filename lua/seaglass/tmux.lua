-- tmux 支援：偵測、向 tmux 查 pane 位置與設定。M.run 可在測試裡替換。
local M = {}

function M.active(env)
  env = env or vim.env
  return env.TMUX ~= nil and env.TMUX ~= "" and env.TMUX_PANE ~= nil
end

-- 在 nvim 所在的 pane 上執行 tmux 指令，回傳 stdout；失敗回傳 nil
function M.run(args)
  local ok, res = pcall(function() return vim.system(args, { text = true, timeout = 1000 }):wait() end)
  if ok and res.code == 0 then
    return vim.trim(res.stdout)
  end
end

local fields = {
  "pane_left", "pane_top", "status", "status-position", "allow-passthrough",
  "client_cell_width", "client_cell_height", "client_termname", "window_active", "client_tty",
  "session_attached", "window_zoomed_flag", "pane_active",
}

-- 回傳 { left, top, status_top, passthrough, cell_w, cell_h, term, window_active, tty, visible }；tmux 查不到回傳 nil
-- visible：pane 所在的 window 是作用中、session 有 client 連著，而且沒被同 window 的其他 pane 放大蓋住
-- status_top 是狀態列在上方時佔的列數（pane_top 不含狀態列）
function M.info()
  local fmt = table.concat(vim.tbl_map(function(f) return "#{" .. f .. "}" end, fields), "|")
  local out = M.run({ "tmux", "display-message", "-p", "-t", vim.env.TMUX_PANE, fmt })
  if not out then
    return nil
  end
  local v = vim.split(out, "|", { plain = true })
  local lines = v[3] == "off" and 0 or (tonumber(v[3]) or 1)
  return {
    left = tonumber(v[1]) or 0,
    top = tonumber(v[2]) or 0,
    status_top = v[4] == "top" and lines or 0,
    passthrough = v[5],
    cell_w = tonumber(v[6]),
    cell_h = tonumber(v[7]),
    term = v[8],
    window_active = v[9] == "1",
    tty = v[10] ~= "" and v[10] or nil,
    visible = v[9] == "1" and (tonumber(v[11]) or 0) > 0 and not (v[12] == "1" and v[13] ~= "1"),
  }
end

-- 優先用 PATH 上的 nvim（brew upgrade 後路徑仍有效），拿不到才用 progpath
function M.nvim_path()
  local p = vim.fn.exepath("nvim")
  return p ~= "" and p or vim.v.progpath
end

-- 把這個 nvim 的 server 記在所屬 pane 的 @seaglass，並在 tmux 全域登記同步指令 @seaglass_sync。
-- 指令只用 nvim 的絕對路徑與模組名，不含套件路徑；tmux.conf 的 hook 展開這個 option 即可
function M.register()
  if vim.v.servername == "" then
    return
  end
  local sync = [=[tmux list-panes -a -F '#{@seaglass}' | while read -r s; do [ -n "$s" ] && %s --server "$s" --remote-expr 'luaeval("require([[seaglass]]).sync()")' >/dev/null 2>&1 & done]=]
  M.run({ "tmux", "set-option", "-p", "-t", vim.env.TMUX_PANE, "@seaglass", vim.v.servername })
  M.run({ "tmux", "set-option", "-g", "@seaglass_sync", sync:format(vim.fn.shellescape(M.nvim_path())) })
end

function M.unregister()
  M.run({ "tmux", "set-option", "-pu", "-t", vim.env.TMUX_PANE, "@seaglass" })
end

return M
