local Util = require("flash.util")

local M = {}

-- Sessions can share a namespace. Keep track of the buffers we drew in
-- until the next clear, even if their windows have since closed.
---@type table<number, table<number, boolean>>
local marked = {}

---@class Flash.WindowDecorations
---@field buf number
---@field marks table[]

-- Ephemeral marks live for one redraw. Invalidate the previous views as well
-- as the new ones, including windows that just became excluded.
---@param state Flash.State
---@param reuse? boolean Keep verified inline scopes for the next update.
function M.clear(state, reuse)
  if state.inline then
    require("flash.inline").clear(state, reuse)
  end
  if state.window_labels then
    for win in pairs(state.decorations or {}) do
      if (not state.visible or not state.cache:get(win)) and vim.api.nvim_win_is_valid(win) then
        vim.api.nvim__redraw({ win = win, valid = false, flush = false })
      end
    end
    state.decorations = nil
    return
  end
  local ns = state.ns
  for buf in pairs(marked[ns] or {}) do
    if vim.api.nvim_buf_is_valid(buf) then
      vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    end
  end
  marked[ns] = nil
end

-- on_win owns only the current window's redraw. Keep searching, formatting
-- and all position calculations outside this callback.
---@param state Flash.State
function M.draw(state, win, buf)
  local view = state.decorations[win]
  if view and view.buf == buf then
    for _, mark in ipairs(view.marks) do
      vim.api.nvim_buf_set_extmark(buf, state.ns, mark[1], mark[2], mark[3])
    end
  end
end

local function set_extmark(state, win, buf, row, col, opts)
  if state.inline and opts.virt_text_pos == "inline" then
    local view = state.inline[win]
    if view and view.buf == buf then
      vim.api.nvim_buf_set_extmark(buf, view.ns, row, col, opts)
    end
    return
  end
  if state.decorations then
    local view = state.decorations[win]
    if not view then
      view = { buf = buf, marks = {} }
      state.decorations[win] = view
    end
    opts.ephemeral = true
    table.insert(view.marks, { row, col, opts })
    return
  end
  local ns = state.ns
  marked[ns] = marked[ns] or {}
  marked[ns][buf] = true
  vim.api.nvim_buf_set_extmark(buf, ns, row, col, opts)
end

function M.setup()
  if vim.g.vscode then
    local hls = {
      FlashBackdrop = { fg = "#545c7e" },
      FlashCurrent = { bg = "#ff966c", fg = "#1b1d2b" },
      FlashLabel = { bg = "#ff007c", bold = true, fg = "#c8d3f5" },
      FlashMatch = { bg = "#3e68d7", fg = "#c8d3f5" },
    }
    for hl_group, hl in pairs(hls) do
      hl.default = true
      vim.api.nvim_set_hl(0, hl_group, hl)
    end
  else
    local links = {
      FlashBackdrop = "Comment",
      FlashMatch = "Search",
      FlashCurrent = "IncSearch",
      FlashLabel = "Substitute",
      FlashPrompt = "MsgArea",
      FlashPromptIcon = "Special",
    }
    for hl_group, link in pairs(links) do
      vim.api.nvim_set_hl(0, hl_group, { link = link, default = true })
    end
  end
end
M.setup()

---@param state Flash.State
function M.backdrop(state)
  for _, win in ipairs(state.wins) do
    local info = vim.fn.getwininfo(win)[1]
    local buf = vim.api.nvim_win_get_buf(win)
    local from = { info.topline, 0 }
    local to = { info.botline + 1, 0 }
    if state.win == win and not state.opts.search.wrap then
      if state.opts.search.forward then
        from = { state.pos[1], state.pos[2] + 1 }
      else
        to = state.pos
      end
    end
    -- we need to create a backdrop for each line because of the way
    -- extmarks priority rendering works
    for line = from[1], to[1] do
      set_extmark(state, win, buf, line - 1, line == from[1] and from[2] or 0, {
        hl_group = state.opts.highlight.groups.backdrop,
        end_row = line == to[1] and line - 1 or line,
        hl_eol = line ~= to[1],
        end_col = line == to[1] and to[2] or from[2],
        priority = state.opts.highlight.priority,
        strict = false,
      })
    end
  end
end

---@param state Flash.State
function M.cursor(state)
  for _, win in ipairs(state.wins) do
    local opts = { cursor = true, win = win }
    if state.window_labels then
      opts.valid = false
      opts.flush = false
    end
    vim.api.nvim__redraw(opts)
  end
end

---@param state Flash.State
function M.update(state)
  if not state.inline then
    M.clear(state)
  end
  if state.window_labels then
    state.decorations = {}
  end

  if state.opts.highlight.backdrop then
    M.backdrop(state)
  end

  local style = state.opts.label.style
  local after = state.opts.label.after
  after = after == true and { 0, 1 } or after
  ---@cast after number[]
  local before = state.opts.label.before
  before = before == true and { 0, -1 } or before
  ---@cast before number[]

  if style == "inline" and before then
    -- Inline text is inserted before the byte. Keep the configured offset
    -- intact for subsequent redraws and sessions that reuse the same table.
    before = { before[1], before[2] + 1 }
  end

  -- Flash positions are inclusive. Extmarks end just after the character,
  -- including any combining marks. Matches usually arrive in row order.
  local last_buf, last_row, line
  local function end_col(buf, row, col)
    if buf ~= last_buf or row ~= last_row then
      last_buf, last_row = buf, row
      line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
    end
    if col >= #line then
      return #line
    end
    if line:byte(col + 1) < 128 and (line:byte(col + 2) or 0) < 128 then
      return col + 1
    end
    return vim.fn.byteidx(line, vim.fn.charidx(line, col) + 1)
  end

  local target = state.target

  ---@type table<string, {win: number, buf: number, row: number, col: number, text:string[][]}>
  local extmarks = {}

  ---@param match Flash.Match
  ---@param pos number[]
  ---@param offset number[]
  ---@param is_after boolean
  local function label(match, pos, offset, is_after)
    local buf = vim.api.nvim_win_get_buf(match.win)
    local cursor = vim.api.nvim_win_get_cursor(match.win)
    local pos2 = Util.offset_pos(buf, pos, offset)
    local row, col = pos2[1] - 1, pos2[2]
    -- Keep the cursor visible on point jumps. A range can still need a label
    -- here to distinguish nested selections with the same boundary.
    if cursor[1] == row + 1 and cursor[2] == col and match.win == state.win and state.opts.jump.pos ~= "range" then
      return
    end
    if match.fold then
      -- set the row to the fold start
      row = match.fold - 1
      col = 0
    end

    local hl_group = state.opts.highlight.groups.label
    if state.rainbow then
      hl_group = state.rainbow:get(match)
    elseif
      -- set hl_group to current if the match is the current target
      -- and the target is a single character
      target
      and target.win == match.win
      and target.pos[1] == row + 1
      and target.pos[2] == col
      and target.pos == target.end_pos
    then
      hl_group = state.opts.highlight.groups.current
    end
    if match.label == "" then
      -- when empty label, highlight the position
      set_extmark(state, match.win, buf, row, col, {
        hl_group = hl_group,
        end_row = row,
        end_col = end_col(buf, row, col),
        strict = false,
        priority = state.opts.highlight.priority + 2,
      })
    else
      -- Nested ranges can place multiple labels at one byte. Build a single
      -- virtual-text mark there so each label remains visible.
      local key = (state.decorations and match.win or buf) .. ":" .. row .. ":" .. col
      extmarks[key] = extmarks[key] or { win = match.win, buf = buf, row = row, col = col, text = {} }
      local text = state.opts.label.format({
        state = state,
        match = match,
        hl_group = hl_group,
        after = is_after,
      })
      -- Prepend the new label while preserving its formatter's chunk order.
      for i = #text, 1, -1 do
        table.insert(extmarks[key].text, 1, text[i])
      end
    end
  end

  for _, match in ipairs(state.results) do
    local buf = vim.api.nvim_win_get_buf(match.win)

    local highlight = state.opts.highlight.matches
    if match.highlight ~= nil then
      highlight = match.highlight
    end

    if highlight then
      set_extmark(state, match.win, buf, match.pos[1] - 1, match.pos[2], {
        end_row = match.end_pos[1] - 1,
        end_col = end_col(buf, match.end_pos[1] - 1, match.end_pos[2]),
        hl_group = target
            and match.win == target.win
            and match.pos == target.pos
            and state.opts.highlight.groups.current
          or state.opts.highlight.groups.match,
        strict = false,
        priority = state.opts.highlight.priority + 1,
      })
    end
  end

  for _, match in ipairs(state.results) do
    if match.label and after then
      label(match, match.end_pos, after, true)
    end
    if match.label and before then
      label(match, match.pos, before, false)
    end
  end

  for _, extmark in pairs(extmarks) do
    set_extmark(state, extmark.win, extmark.buf, extmark.row, extmark.col, {
      virt_text = extmark.text,
      virt_text_pos = style,
      strict = false,
      priority = state.opts.highlight.priority + 2,
    })
  end

  M.cursor(state)
end

return M
