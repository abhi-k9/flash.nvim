local Repeat = require("flash.repeat")

-- The jump commands return their session after the input loop exits so a
-- caller can inspect the pattern and matches.
---@class Flash.Commands
local M = {}

---@param opts? Flash.State.Config|{}
---@return Flash.State
function M.jump(opts)
  local state = Repeat.get_state("jump", opts)
  state:loop()
  return state
end

---@param opts? Flash.State.Config|{}
---@return Flash.State
function M.treesitter(opts)
  return require("flash.plugins.treesitter").jump(opts)
end

---@param opts? Flash.State.Config|{}
---@return Flash.State
function M.treesitter_search(opts)
  return require("flash.plugins.treesitter").search(opts)
end

---@param opts? Flash.State.Config|{}
---@return Flash.State
function M.remote(opts)
  local Config = require("flash.config")
  opts = Config.get({ mode = "remote" }, opts)
  return M.jump(opts)
end

---@param enabled? boolean Omit to toggle command-line search labels.
---@return boolean enabled
function M.toggle(enabled)
  local Search = require("flash.plugins.search")
  return Search.toggle(enabled)
end

---@return string text Current prompt text, including its prefix, or an empty string when cleared.
function M.prompt()
  return require("flash.prompt").prompt or ""
end

return M
