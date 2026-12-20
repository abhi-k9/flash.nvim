local Config = require("flash.config")
local Pos = require("flash.search.pos")
local Repeat = require("flash.repeat")
local Util = require("flash.util")

local M = {}

---@class Flash.Match.TS: Flash.Match
---@field node TSNode

---@param win number
---@param buf number
---@param line_count number
---@param nodes TSNode[]
---@param linewise? table<string, boolean>
---@param parent_depth number Depth of the first already emitted ancestor, or -1 at the root.
---@return Flash.Match.TS[]
local function node_matches(win, buf, line_count, nodes, linewise, parent_depth)
  -- Treesitter uses zero-based rows and an exclusive end. Flash uses cursor
  -- coordinates (one-based rows, zero-based byte columns) and an inclusive end.
  ---@type Flash.Match.TS[]
  local ret = {}
  local first = true
  local last_row, last_line
  ---@type table<string, Flash.Match.TS>
  local done = {}
  for _, node in ipairs(nodes) do
    local range = { node:range() }
    ---@type Flash.Match.TS
    local match = {
      node = node,
      pos = { range[1] + 1, range[2] },
      end_pos = { range[3] + 1, range[4] - 1 },
      first = first,
    }
    first = false
    -- Nodes can start past the last line (e.g. the root of an empty buffer)
    if match.pos[1] > line_count then
      match.pos = { line_count, 0 }
    end
    -- A root can end on the virtual line after EOF. Use the last real
    -- line and its end-of-line byte offset as the selection boundary.
    if match.end_pos[1] > line_count then
      match.end_pos[1] = line_count
      match.end_pos[2] = #vim.api.nvim_buf_get_lines(buf, match.end_pos[1] - 1, match.end_pos[1], false)[1]
    elseif match.end_pos[2] == -1 and match.end_pos[1] > 1 then
      -- If the end points to the start of the next line, move it to the
      -- end of the previous line.
      -- Otherwise operations include the first character of the next line
      local line = vim.api.nvim_buf_get_lines(buf, match.end_pos[1] - 2, match.end_pos[1] - 1, false)[1]
      match.end_pos[1] = match.end_pos[1] - 1
      match.end_pos[2] = #line
    elseif match.end_pos[2] == -1 then
      -- empty node at the start of the buffer (e.g. empty buffer with 'noeol')
      match.end_pos[2] = 0
    elseif range[4] > 1 then
      -- The parser reports an exclusive byte offset. A single byte back
      -- can point into a UTF-8 sequence rather than to its first byte.
      if last_row ~= range[3] then
        last_row = range[3]
        last_line = vim.api.nvim_buf_get_lines(buf, last_row, last_row + 1, false)[1]
      end
      local col = match.end_pos[2]
      match.end_pos[2] = col < #last_line and col + vim.str_utf_start(last_line, col + 1) or #last_line
    end
    local id = table.concat({ match.pos[1], match.pos[2], match.end_pos[1], match.end_pos[2] }, ":")
    if not done[id] then
      done[id] = match
      ret[#ret + 1] = match
    end
    -- A parent and child can share one label. Keep the first node and honor
    -- linewise selection if either node type requests it for this range.
    if linewise and linewise[node:type()] then
      done[id].linewise = true
    end
  end

  -- Assign greater depth to earlier nodes. The selection loop uses the
  -- greatest depth as its initial target before stepping through parents.
  for m, match in ipairs(ret) do
    match.pos = Pos(match.pos)
    match.end_pos = Pos(match.end_pos)
    match.win = win
    match.depth = parent_depth + 1 + #ret - m
  end
  return ret
end

-- Limit the parsed trees to one synchronous matcher call so edits and
-- injection changes are picked up by the next update.
---@param win number
---@param linewise? table<string, boolean>
---@param unique? boolean Omit parents already emitted for a previous search hit.
---@return fun(pos: Pos): Flash.Match.TS[]
local function node_lookup(win, linewise, unique)
  local buf = vim.api.nvim_win_get_buf(win)
  local line_count = vim.api.nvim_buf_line_count(buf)
  local parser, err = vim.treesitter.get_parser(buf)
  local tree_count = 0
  local trees = {} ---@type vim.treesitter.LanguageTree[]
  if parser then
    parser:parse(true)
    local seen = {}
    parser:for_each_tree(function(tstree, tree)
      tree_count = tree_count + 1
      -- named_node_for_range searches all regions of a language tree.
      if tstree and not seen[tree] then
        seen[tree] = true
        trees[#trees + 1] = tree
      end
    end)
  else
    vim.notify(err, vim.log.levels.WARN, { title = "flash.nvim" })
    vim.api.nvim_input("<esc>")
  end

  -- A node ID is unique only inside one syntax tree. Keep the original
  -- traversal for injections and for filters that inspect every hit.
  local depths = unique and tree_count == 1 and {} or nil
  return function(pos)
    local parent_depth = -1
    local range = { pos[1] - 1, pos[2], pos[1] - 1, pos[2] }
    local nodes = {} ---@type TSNode[]
    for _, tree in ipairs(trees) do
      local node = tree:named_node_for_range(range)
      while node do
        local depth = depths and depths[node:id()]
        if depth then
          parent_depth = depth
          break
        end
        nodes[#nodes + 1] = node
        node = node:parent()
      end
    end
    local matches = node_matches(win, buf, line_count, nodes, linewise, parent_depth)
    if depths then
      for _, match in ipairs(matches) do
        depths[match.node:id()] = match.depth
      end
    end
    return matches
  end
end

---@param win number
---@param pos? Pos
---@param linewise? table<string, boolean>
---@return Flash.Match.TS[] matches Inner nodes precede their parents within each tree.
function M.get_nodes(win, pos, linewise)
  pos = pos or Pos(win)
  return node_lookup(win, linewise)(pos)
end

---@param win window
---@param state Flash.State
function M.matcher(win, state)
  local labels = state:labels()
  local ret = M.get_nodes(win, state.pos, state.opts.treesitter.linewise)

  for i = 1, #ret do
    ret[i].label = labels[i]
  end
  return ret
end

---@param opts? Flash.Config
function M.jump(opts)
  local state = Repeat.get_state(
    "treesitter",
    Config.get({ mode = "treesitter" }, opts, {
      matcher = M.matcher,
      labeler = function() end,
      search = { multi_window = false, wrap = true, incremental = false, max_length = 0 },
    })
  )

  ---@type Flash.Match?
  local current
  for _, m in ipairs(state.results) do
    ---@cast m Flash.Match.TS
    if not current or m.depth > current.depth then
      current = m
    end
  end
  if state.opts.jump.autojump then
    current = state:jump(current)
  end

  state:loop({
    abort = function()
      Util.exit()
    end,
    actions = {
      [";"] = "next",
      [","] = "prev",
      ["next"] = function()
        current = state:jump({ match = current, forward = false })
      end,
      ["prev"] = function()
        current = state:jump({ forward = true, match = current })
      end,
      [Util.CR] = function()
        state:jump(current and current.label or nil)
        return false
      end,
    },
    jump_on_max_length = false,
  })

  return state
end

---@param opts? Flash.Config
function M.search(opts)
  opts = Config.get({ mode = "treesitter_search" }, opts, {
    matcher = function(win, state, bounds)
      local Search = require("flash.search")
      local search = Search.new(win, state)
      local hits = search:get(bounds)
      if #hits == 0 then
        return hits
      end
      local nodes_at = node_lookup(win, state.opts.treesitter.linewise, not state.opts.filter)
      local matches = {} ---@type Flash.Match[]
      for _, m in ipairs(hits) do
        -- don't add labels to the search results
        m.label = false
        table.insert(matches, m)
        for _, n in ipairs(nodes_at(m.pos)) do
          -- don't highlight treesitter nodes. Use labels only
          n.highlight = false
          table.insert(matches, n)
        end
      end
      return matches
    end,
  })

  opts.search.exclude = vim.deepcopy(opts.search.exclude)
  table.insert(opts.search.exclude, function(win)
    local buf = vim.api.nvim_win_get_buf(win)
    return vim.treesitter.get_parser(buf) == nil
  end)

  local state = Repeat.get_state("treesitter-search", opts)
  state:loop({
    abort = function()
      Util.exit()
    end,
  })
  return state
end

return M
