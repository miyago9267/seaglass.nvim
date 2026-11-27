-- kitty graphics protocol：組出傳送與刪除序列，經 nvim_ui_send 送到終端。
-- Phase 2（tmux）只需要改 wrap（passthrough，每個 ESC 加倍）與 origin（加上 pane 偏移）。
local M = {}

-- 低於 cell 背景的 z 值：CursorLine、Visual、float 才會蓋在圖上
M.z = -1073741825

function M.wrap(seq)
  return seq
end

-- 圖左上角在終端上的 1-based (row, col)
function M.origin()
  return 1, 1
end

-- 同一個終端裡每個 nvim 用不同的 image id，互不覆蓋、不誤刪
function M.image_id(pid)
  return (pid or vim.uv.os_getpid()) % 0xFFFFFF + 1
end

-- 傳檔案路徑（t=f），C=1 讓游標不動；先存再還原游標位置
function M.transmit(id, path, cols, rows)
  local row, col = M.origin()
  return M.wrap(
    ("\27[s\27[%d;%dH\27_Ga=T,t=f,f=100,i=%d,p=1,c=%d,r=%d,z=%d,C=1,q=2;%s\27\\\27[u"):format(
      row, col, id, cols, rows, M.z, vim.base64.encode(path)
    )
  )
end

function M.delete(id)
  return M.wrap(("\27_Ga=d,d=I,i=%d,q=2\27\\"):format(id))
end

function M.send(seq)
  vim.api.nvim_ui_send(seq)
end

return M
