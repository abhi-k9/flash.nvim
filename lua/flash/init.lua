assert(vim.fn.has("nvim-0.12") == 1, "flash.nvim requires Neovim 0.12 or newer")

---@type Flash.Commands
local M = {}

---@param opts? Flash.Config
function M.setup(opts)
  require("flash.config").setup(opts)
end

-- A config can require('flash') at startup. Load the command implementations
-- when a caller first looks up a command such as jump or treesitter.
return setmetatable(M, {
  __index = function(_, k)
    return require("flash.commands")[k]
  end,
})
