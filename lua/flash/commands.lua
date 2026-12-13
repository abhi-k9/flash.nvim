local Repeat = require("flash.repeat")

-- The jump commands return their session after the input loop exits so a
-- caller can inspect the pattern and matches.
---@class Flash.Commands
local M = {}

-- getcharstr() input is absent from Neovim's redo buffer. Remember the
-- confirmed local motion separately from the most recent navigation jump.
---@type { operator: string, pattern: string, forward: boolean }?
local motion

---@param opts? Flash.State.Config|{}
---@return Flash.State
function M.jump(opts)
  local op = vim.fn.mode(1):sub(1, 2) == "no" and vim.v.operator or nil
  if Repeat.is_repeat and motion and motion.operator == op and not opts then
    -- Never wrap a destructive repeat around the buffer or reverse direction.
    local state = require("flash.state").new({
      pattern = motion.pattern,
      search = { forward = motion.forward, wrap = false },
    })
    local target = state.target
    if target and target.pos ~= state.pos and (state.pos < target.pos) == motion.forward then
      state:jump()
    elseif op == "c" then
      -- A failed change still has its replacement text in the redo buffer.
      -- Interrupt it before those bytes can be applied to an empty motion.
      vim.api.nvim_input("<C-c>")
    end
    state:hide()
    return state
  end

  local state = Repeat.get_state("jump", opts)
  state:loop()
  if op and op ~= "y" and state.selected then
    motion = nil
    -- A different label or remote target still needs a fresh choice.
    if
      not opts
      and not state.opts.action
      and state.selected == state.target
      and state.selected.win == state.win
      and state.selected.pos ~= state.pos
      and not state.pattern:empty()
    then
      motion = { operator = op, pattern = state.pattern(), forward = state.pos < state.selected.pos }
    end
  end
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
