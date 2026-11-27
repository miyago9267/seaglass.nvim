local M = {}

function M.check()
  local sg = require("seaglass")
  local image = require("seaglass.image")
  vim.health.start("seaglass")

  if vim.fn.has("nvim-0.12") == 1 then
    vim.health.ok("Neovim >= 0.12")
  else
    vim.health.error("Neovim 0.12+ required (nvim_ui_send)")
  end

  for _, c in ipairs(sg.checks) do
    local msg = c[2](vim.env)
    if msg then
      vim.health.warn(c[1] .. ": " .. msg)
    else
      vim.health.ok(c[1])
    end
  end

  local w, h, source = image.grid_px()
  vim.health.info(("grid size: %dx%d px (%s)"):format(w, h, source))
  if source == "fallback" then
    vim.health.warn("tty pixel size unavailable, assuming a 1:2 cell aspect ratio")
  end
  vim.health.info("cache dir: " .. image.cache_dir())
  vim.health.info("enabled: " .. tostring(sg.is_enabled()))
end

return M
