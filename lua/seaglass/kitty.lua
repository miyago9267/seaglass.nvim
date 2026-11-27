-- kitty graphics protocol：組出傳送與刪除序列，經 nvim_ui_send 送到終端。
-- 在 tmux 裡用 passthrough 包裝（每個 ESC 加倍），並把位置加上 pane 偏移。
local tmux = require("seaglass.tmux")
local M = {}

-- 低於 cell 背景的 z 值：CursorLine、Visual、float 才會蓋在圖上
M.z = -1073741825

function M.wrap(seq)
  if tmux.active() then
    return "\27Ptmux;" .. seq:gsub("\27", "\27\27") .. "\27\\"
  end
  return seq
end

-- 圖左上角在終端上的 1-based (row, col)
function M.origin(info)
  info = info or (tmux.active() and tmux.info())
  if info then
    return info.status_top + info.top + 1, info.left + 1
  end
  return 1, 1
end

-- 同一個終端裡每個 nvim 用不同的 image id，互不覆蓋、不誤刪
function M.image_id(pid)
  return (pid or vim.uv.os_getpid()) % 0xFFFFFF + 1
end

-- 傳檔案路徑（t=f），C=1 讓游標不動；先存再還原游標位置
function M.transmit(id, path, cols, rows, row, col)
  if not row then
    row, col = M.origin()
  end
  return M.wrap(
    ("\27[s\27[%d;%dH\27_Ga=T,t=f,f=100,i=%d,p=1,c=%d,r=%d,z=%d,C=1,q=2;%s\27\\\27[u"):format(
      row, col, id, cols, rows, M.z, vim.base64.encode(path)
    )
  )
end

function M.delete(id, raw)
  local seq = ("\27_Ga=d,d=I,i=%d,q=2\27\\"):format(id)
  return raw and seq or M.wrap(seq)
end

-- 直接寫進 tmux client 的 tty，不經 passthrough；pane 已不可見時 passthrough 會被 tmux 丟掉
function M.send_tty(tty, seq)
  local f = io.open(tty, "w")
  if f then
    f:write(seq)
    f:close()
  end
end

function M.send(seq)
  vim.api.nvim_ui_send(seq)
end

return M
