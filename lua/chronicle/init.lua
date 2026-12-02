local config = require("chronicle.config")
local ui = require("chronicle.ui")

local M = {}

local initialized = false

---@param opts? table
function M.setup(opts)
  config.setup(opts)
  if not initialized then
    initialized = true
    vim.api.nvim_create_autocmd("ColorScheme", {
      group = vim.api.nvim_create_augroup("ChronicleHighlights", { clear = true }),
      callback = function()
        config.setup_highlights()
      end,
    })
  end
end

function M.open()
  if not initialized then
    M.setup()
  end
  ui.open()
end

function M.close()
  ui.close()
end

function M.toggle()
  if not initialized then
    M.setup()
  end
  ui.toggle()
end

return M
