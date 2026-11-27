-- 測試共用工具。用 `nvim --headless -u NONE -c "luafile tests/seaglass_test.lua"` 執行。
local T = {}

T.root = vim.fn.getcwd()
vim.opt.rtp:prepend(T.root)
vim.o.termguicolors = true
vim.o.swapfile = false

T.failures, T.count = 0, 0

function T.eq(actual, expected, msg)
  if not vim.deep_equal(actual, expected) then
    error(string.format("%s: expected %s, got %s", msg or "assert", vim.inspect(expected), vim.inspect(actual)), 2)
  end
end

function T.ok(cond, msg)
  if not cond then
    error(msg or "assertion failed", 2)
  end
end

-- 等 main loop 處理非同步工作，最多 5 秒
function T.wait(cond)
  T.ok(vim.wait(5000, cond, 10), "timeout waiting for condition")
end

function T.test(name, fn)
  T.count = T.count + 1
  local ok, err = pcall(fn)
  if ok then
    io.stdout:write("ok  " .. name .. "\n")
  else
    T.failures = T.failures + 1
    io.stderr:write("FAIL " .. name .. ": " .. tostring(err) .. "\n")
  end
end

function T.finish()
  io.stdout:write(("%d tests, %d failed\n"):format(T.count, T.failures))
  vim.cmd(T.failures == 0 and "qa!" or "cquit 1")
end

return T
