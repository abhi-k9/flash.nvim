---@class Flash.Labeler
---@field state Flash.State
---@field used table<string, string> Reusable labels keyed by window and position or range.
---@field labels string[]
local M = {}
M.__index = M

function M.new(state)
  local self = setmetatable({}, M)
  self.state = state
  self.used = {}
  self:reset()
  return self
end

function M:labeler()
  return function()
    return self:update()
  end
end

function M:update()
  self:reset()

  if self.state.pattern.length < self.state.opts.label.min_pattern_length then
    return
  end

  local matches = self:filter()

  -- Reserve reusable labels before assigning any remaining label to a new match.
  if next(self.used) then
    for _, match in ipairs(matches) do
      if not self:label(match, true) then
        break
      end
    end
  end

  for _, match in ipairs(matches) do
    if not self:label(match) then
      break
    end
  end
end

function M:reset()
  local skip = {} ---@type table<string, boolean>
  self.labels = {}

  for _, l in ipairs(self.state:labels()) do
    if not skip[l] then
      self.labels[#self.labels + 1] = l
      skip[l] = true
    end
  end
  if not self.state.opts.search.max_length or self.state.pattern.length < self.state.opts.search.max_length then
    -- Literal and fuzzy continuations depend on the text alone. A search
    -- regex or custom mode can depend on the window (for example, \%#).
    local mode = self.state.pattern.mode
    local shared = mode == "exact"
      or mode == "fuzzy"
      or (mode == "search" and not self.state.pattern.skip:find("\\", 1, true))
    local seen = {}
    for _, win in ipairs(self.state.wins) do
      local scope = shared and vim.api.nvim_win_get_buf(win) or win
      if not seen[scope] then
        self.labels = self:skip(win, self.labels)
        seen[scope] = true
      end
    end
  end
  -- Reassign ordinary labels each pass. A matcher can opt a result out
  -- of assignment by setting its label to false.
  for _, m in ipairs(self.state.results) do
    if m.label ~= false then
      m.label = nil
    end
  end
end

---@param label string
---@return boolean available
---@return number? index
function M:valid(label)
  for i, candidate in ipairs(self.labels) do
    if candidate == label then
      return true, i
    end
  end
  return false
end

-- Labels are unique and ordered by preference. Claiming one keeps the
-- remaining keys in order without rebuilding the list for every match.
---@param label string
---@return boolean claimed
function M:use(label)
  local available, index = self:valid(label)
  if available then
    table.remove(self.labels, index)
  end
  return available
end

---@param m Flash.Match
---@param used boolean?
function M:label(m, used)
  if m.label ~= nil then
    return true
  end
  -- A text match grows as the user types. Treesitter nodes can instead
  -- share a start, so each distinct range needs its own reusable label.
  local pos = m.pos:id(m.win, m.depth and m.end_pos)
  local label ---@type string?
  if used then
    label = self.used[pos]
  else
    label = self.labels[1]
  end
  if label and self:use(label) then
    local reuse = self.state.opts.label.reuse == "all"
      or (self.state.opts.label.reuse == "lowercase" and label:lower() == label)

    if reuse then
      self.used[pos] = label
    end
    m.label = label
  end
  return #self.labels > 0
end

function M:filter()
  ---@type Flash.Match[]
  local ret = {}

  local target = self.state.target

  local from = vim.api.nvim_win_get_cursor(self.state.win)
  ---@type table<number, table<number, boolean>>
  local folds = {}

  -- only label visible matches
  for _, match in ipairs(self.state.results) do
    -- The current target is already reachable with Enter.
    local skip = (target and match.pos == target.pos)
      and not self.state.opts.label.current
      and match.win == self.state.win

    -- Fold start lines are local to each window.
    if not skip and match.fold then
      folds[match.win] = folds[match.win] or {}
      skip = folds[match.win][match.fold]
      folds[match.win][match.fold] = true
    end

    if not skip then
      table.insert(ret, match)
    end
  end

  -- Read the editor width once. The comparator runs many times per match.
  local columns = vim.go.columns
  local cursor_offset = from[1] * columns + from[2]
  -- sort by current win, other win, then by distance
  table.sort(ret, function(a, b)
    local use_distance = self.state.opts.label.distance and a.win == self.state.win

    if a.win ~= b.win then
      local aw = a.win == self.state.win and 0 or a.win
      local bw = b.win == self.state.win and 0 or b.win
      return aw < bw
    end
    if use_distance then
      local da = a.pos[1] * columns + a.pos[2]
      local db = b.pos[1] * columns + b.pos[2]
      return math.abs(cursor_offset - da) < math.abs(cursor_offset - db)
    end
    if a.pos[1] ~= b.pos[1] then
      return a.pos[1] < b.pos[1]
    end
    return a.pos[2] < b.pos[2]
  end)
  return ret
end

-- Remove labels that could extend the pattern anywhere in this window's buffer.
---@param win window
---@param labels string[]
---@return string[] available Labels that can be used without consuming more search text.
function M:skip(win, labels)
  local pattern = self.state.pattern.skip

  -- skip all labels if the pattern is empty
  if pattern == "" then
    return {}
  end

  -- skip all labels if the pattern is invalid
  local ok = pcall(vim.regex, pattern)
  if not ok then
    return {}
  end

  -- An odd trailing backslash would escape the first byte of our suffix.
  local trailing = pattern:match("(\\+)$")
  if trailing and #trailing % 2 == 1 then
    return {}
  end

  local ignorecase = vim.go.ignorecase
  local literal_backslash = vim.go.cpoptions:find("l", 1, true) ~= nil
  vim.api.nvim_win_call(win, function()
    while #labels > 0 do
      -- Numeric escapes keep punctuation literal and prevent uppercase labels
      -- from changing 'smartcase'. With 'cpo-l' only standalone atoms work.
      local atoms = {}
      for i, code in ipairs(vim.fn.str2list(table.concat(labels))) do
        atoms[i] = literal_backslash and "\\%d" .. code or ("\\U%08x"):format(code)
      end
      local group = literal_backslash and "\\%(" .. table.concat(atoms, "\\|") .. "\\)"
        or "[" .. table.concat(atoms) .. "]"
      -- Reset magic before closing the group, even if the input used \v.
      local p = "\\%(" .. pattern .. "\\m\\)\\zs" .. group
      local pos
      ok, pos = pcall(vim.fn.searchpos, p, "cnw")

      if not ok then
        labels = {}
        break
      end

      -- not found, we're done
      if pos[1] == 0 then
        return
      end

      local line = vim.api.nvim_buf_get_lines(0, pos[1] - 1, pos[1], false)[1]
      local char = vim.fn.strpart(line, pos[2] - 1, 1, true)

      local label_count = #labels
      local lower = ignorecase and vim.fn.tolower(char) or char
      local upper = ignorecase and vim.fn.toupper(char) or char
      labels = vim.tbl_filter(function(c)
        return c ~= lower and c ~= upper
      end, labels)

      -- A pattern with its own match boundaries can report a different byte.
      -- Stop if the lookup did not remove a label.
      if label_count == #labels then
        labels = {}
        break
      end
    end
  end)
  return labels
end

return M
