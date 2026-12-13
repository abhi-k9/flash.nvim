local require = require("flash.require")

local State = require("flash.state")

local M = {}

---@type {is_repeat:boolean, fn:fun()}[]
M._funcs = {}
M._repeat = nil

-- Record a harmless g@ motion as the last change, then install the callback
-- that Vim will invoke when the user repeats that change with a dot.
function M.set(fn)
  vim.go.operatorfunc = [[{x -> x}]]
  local visual = vim.fn.mode() == "v"
  vim.cmd("normal! g@l")
  if visual then
    vim.cmd("normal! gv")
  end
  M._repeat = fn
  vim.go.operatorfunc = [[v:lua.require'flash.repeat'._repeat]]
end

M.is_repeat = false
function M.setup()
  if M._did_setup then
    return
  end
  M._did_setup = true
  vim.on_key(function(key, typed)
    -- Replay keys have no typed bytes. A new keystroke in the same input
    -- batch starts a separate command, even before the scheduled reset.
    if typed ~= "" then
      M.is_repeat = false
    end
    if key == "." and vim.fn.mode(1) == "n" and vim.fn.reg_executing() == "" and vim.fn.reg_recording() == "" then
      -- The mapping runs before the scheduled reset. A later, manually
      -- invoked command should start a fresh state.
      M.is_repeat = true
      vim.schedule(function()
        M.is_repeat = false
      end)
    end
  end)
end

---@type table<string, Flash.State>
M._states = {}

---@param mode string
---@param opts? Flash.State.Config
function M.get_state(mode, opts)
  M.setup()
  local last = M._states[mode]
  if (M.is_repeat or (opts and opts.continue)) and last then
    last:show()
    return last
  end
  M._states[mode] = State.new(opts)
  return M._states[mode]
end

return M
