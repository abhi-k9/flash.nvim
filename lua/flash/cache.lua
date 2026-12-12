local Pattern = require("flash.search.pattern")
local Pos = require("flash.search.pos")
local Util = require("flash.util")

---@class Flash.State.Window
---@field win number
---@field buf number
---@field cursor number[] Cursor position when the window was last checked.
---@field topline number
---@field botline number
---@field changedtick number

---@class Flash.Cache
---@field state Flash.State
---@field pattern Flash.Pattern
---@field wins table<window, Flash.State.Window> Most recent snapshot for each window ID.
---@field results table<window, {matches: Flash.Match[]}> Matches for this session's current snapshots.
local M = {}
M.__index = M

---@param state Flash.State
function M.new(state)
  local self = setmetatable({}, M)
  self.state = state
  self.pattern = Pattern.new("", state.opts.search.mode, state.opts.search.trigger)
  self.wins = {}
  self.results = {}
  return self
end

---@return boolean dirty Whether the pattern, origin window, or a window snapshot changed.
function M:update()
  local dirty = false

  -- State edits its Pattern in place. Keep a clone so the next input can be
  -- compared with the pattern that produced the cached matches.
  if self.pattern ~= self.state.pattern then
    self.pattern = self.state.pattern:clone()
    dirty = true
  end

  local win = vim.api.nvim_get_current_win()
  -- Command-line UI windows can temporarily take focus during incsearch.
  if
    self.state.cmdline ~= nil
    and self.state.win ~= win
    and self.state.win
    and vim.api.nvim_win_is_valid(self.state.win)
    and vim.api.nvim_win_get_config(self.state.win).relative == ""
    and vim.api.nvim_win_get_config(win).relative ~= ""
  then
    win = self.state.win
  end
  if self.state.win ~= win then
    self.state.win = win
    self.state.pos = Pos(win)
    self.state.restore_windows = Util.save_layout()
    dirty = true
  end

  local previous = self.state.wins
  self:_update_wins()
  -- Closing or excluding a window can leave every surviving view unchanged.
  -- Drop its snapshot and labels even when no cursor or buffer moved.
  if not vim.deep_equal(previous, self.state.wins) then
    self.wins = {}
    dirty = true
  end
  if dirty then
    self.results = {}
  end

  for _, w in ipairs(self.state.wins) do
    if self:_dirty(w) then
      dirty = true
    end
  end
  return dirty
end

---@param win window
---@return {matches: Flash.Match[]}? result
function M:get_state(win)
  local window = self:get(win)
  if not window then
    return
  end
  if self.results[win] then
    return self.results[win]
  end

  local from = Pos({ window.topline, 0 })
  local to = Pos({ window.botline + 1, 0 })

  if not self.state.opts.search.wrap and win == self.state.win then
    if self.state.opts.search.forward then
      from = self.state.pos
    else
      to = self.state.pos
    end
  end

  local matcher = self.state:get_matcher(win)
  if matcher.update then
    matcher:update()
  end

  self.results[win] = {
    matches = matcher:get({ from = from, to = to }),
  }
  return self.results[win]
end

---@param win window
---@return Flash.State.Window?
function M:get(win)
  return self.wins[win]
end

function M:_update_wins()
  -- prioritize current window
  self.state.wins = { self.state.win }

  if self.state.opts.search.multi_window then
    local keep_current = false

    ---@param w window
    self.state.wins = vim.tbl_filter(function(w)
      local buf = vim.api.nvim_win_get_buf(w)
      local ft = vim.bo[buf].filetype

      for _, exclude in ipairs(self.state.opts.search.exclude) do
        if type(exclude) == "string" and exclude == ft then
          return false
        elseif type(exclude) == "function" and exclude(w) then
          return false
        end
      end
      if w == self.state.win then
        keep_current = true
        return false
      end
      return true
    end, vim.api.nvim_tabpage_list_wins(0))
    if keep_current then
      table.insert(self.state.wins, 1, self.state.win)
    end
  end
end

-- Retain one snapshot and result per window. Scrolling one split should
-- release its previous matches without invalidating other splits.
---@param win window
function M:_dirty(win)
  local info = vim.fn.getwininfo(win)[1]
  local buf = vim.api.nvim_win_get_buf(win)

  ---@type Flash.State.Window
  local state = {
    win = win,
    buf = buf,
    cursor = vim.api.nvim_win_get_cursor(win),
    topline = info.topline,
    botline = info.botline,
    changedtick = vim.b[buf].changedtick,
  }
  if not vim.deep_equal(state, self.wins[win]) then
    self.wins[win] = state
    self.results[win] = nil
    return true
  end
end

return M
