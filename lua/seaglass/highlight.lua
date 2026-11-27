-- 清掉主題底色讓背景圖露出來，以及還原。
local M = {}

function M.normal_bg()
  local bg = vim.api.nvim_get_hl(0, { name = "Normal", link = false }).bg
  if bg then
    return ("#%06x"):format(bg)
  end
  return vim.o.background == "light" and "#ffffff" or "#000000"
end

function M.clear(groups)
  for _, name in ipairs(groups) do
    local hl = vim.api.nvim_get_hl(0, { name = name, link = false })
    hl.bg, hl.ctermbg = nil, nil
    vim.api.nvim_set_hl(0, name, hl)
  end
end

-- 重新套用目前的 colorscheme，所有被清掉的底色一併回來
function M.restore()
  vim.cmd.colorscheme(vim.g.colors_name or "default")
end

return M
