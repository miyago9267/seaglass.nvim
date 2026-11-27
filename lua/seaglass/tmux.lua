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
}

-- 回傳 { left, top, status_top, passthrough, cell_w, cell_h, term, window_active, tty }；tmux 查不到回傳 nil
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
  }
end

return M
