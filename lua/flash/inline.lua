-- Inline text takes up space during layout. Only persistent extmarks
-- contribute to Neovim's measurements for wrapping and cursor columns.
local api = vim.api
local M = {}

---@class Flash.InlineView
---@field buf number
---@field ns number

-- Namespaces cannot be deleted. Reuse anonymous ones across sessions and
-- split churn, keeping at most one per simultaneously labelled view.
local free = {} ---@type number[]

---@param state Flash.State
---@param reuse? boolean Keep verified scopes for surviving views during a search.
function M.clear(state, reuse)
  for win, view in pairs(state.inline) do
    if api.nvim_buf_is_valid(view.buf) then
      api.nvim_buf_clear_namespace(view.buf, view.ns, 0, -1)
    end
    local snapshot = reuse and state.cache:get(win)
    if not snapshot or snapshot.buf ~= view.buf then
      -- Clear the marks before removing their window restriction.
      pcall(api.nvim__ns_set, view.ns, { wins = {} })
      free[#free + 1] = view.ns
      state.inline[win] = nil
    end
  end
  if not reuse then
    state.inline = nil
  end
end

-- Both calls are experimental. Verify the exact scope before writing any
-- marks so a missing or ignored option cannot expose keys in other splits.
local function bind(ns, win)
  api.nvim__ns_set(ns, { wins = { win } })
  local wins = api.nvim__ns_get(ns).wins
  return #wins == 1 and wins[1] == win
end

---@param state Flash.State
---@return boolean
function M.prepare(state)
  state.inline = state.inline or {}
  for _, win in ipairs(state.wins) do
    if not state.inline[win] then
      local ns = table.remove(free) or api.nvim_create_namespace("")
      state.inline[win] = { ns = ns, buf = state.cache:get(win).buf }
      local ok, scoped = pcall(bind, ns, win)
      if not ok or not scoped then
        M.clear(state)
        return false
      end
    end
  end
  return true
end

return M
