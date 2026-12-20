vim.opt.rtp:prepend(arg[1])
local Docs = require("lazy.docs")

local M = {}

-- lazy.docs extracts these Lua source snippets for the marked
-- README blocks. Edit the defaults or suggested spec at their definitions.
function M.update()
  local config = Docs.extract("lua/flash/config.lua", "\nlocal defaults = ({.-\n})")
  Docs.save({
    config = config,
    setup = Docs.extract("scripts/docs.lua", "function M%.suggested%(%)\n%s*return (.-)\nend"),
  })
end

function M.suggested()
  return {
    "abhi-k9/flash.nvim",
    event = "VeryLazy",
    ---@type Flash.Config
    opts = {},
    -- stylua: ignore
    keys = {
      { "s", mode = { "n", "x", "o" }, function() require("flash").jump() end, desc = "Flash" },
      { "S", mode = { "n", "x", "o" }, function() require("flash").treesitter() end, desc = "Flash Treesitter" },
      { "r", mode = "o", function() require("flash").remote() end, desc = "Remote Flash" },
      { "R", mode = { "o", "x" }, function() require("flash").treesitter_search() end, desc = "Treesitter Search" },
      { "<c-s>", mode = { "c" }, function() require("flash").toggle() end, desc = "Toggle Flash Search" },
    },
  }
end
M.update()

return M
