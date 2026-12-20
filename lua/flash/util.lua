local M = {}

M.CR = vim.keycode("<cr>")
M.ESC = vim.keycode("<esc>")
M.BS = vim.keycode("<bs>")
M.EXIT = vim.keycode("<C-\\><C-n>")

function M.exit()
  vim.api.nvim_feedkeys(M.EXIT, "nx", false)
  vim.api.nvim_feedkeys(M.ESC, "n", false)
end

---@param buf number
---@param pos number[] One-based line and zero-based byte column.
---@param offset number[] Line delta and character delta, used for jump and label placement.
---@return number[] (1,0)-indexed position
function M.offset_pos(buf, pos, offset)
  local row = pos[1] + offset[1]
  local ok, lines = pcall(vim.api.nvim_buf_get_lines, buf, row - 1, row, true)
  if not ok or not lines[1] then
    -- A custom label offset can point outside the buffer.
    return { row, math.max(pos[2] + offset[2], 0) }
  end

  local line = lines[1]
  local charidx = vim.fn.charidx(line, math.min(pos[2], #line))
  local col = vim.fn.byteidx(line, math.max(charidx + offset[2], 0))
  -- byteidx() returns -1 beyond the end. Keep the label at this edge.
  return { row, col < 0 and #line or col }
end

function M.get_char()
  vim.api.nvim__redraw({ cursor = true })
  vim.cmd("redraw")
  local ok, ret = pcall(vim.fn.getcharstr)
  return ok and ret ~= M.ESC and ret or nil
end

function M.layout_wins()
  local queue = { vim.fn.winlayout() }
  ---@type table<window, window>
  local wins = {}
  while #queue > 0 do
    local node = table.remove(queue)
    if node[1] == "leaf" then
      wins[node[2]] = node[2]
    else
      vim.list_extend(queue, node[2])
    end
  end
  return wins
end

-- Capture split views at the start of a jump. Abort and remote operators
-- use the returned closure to restore cursor positions, scrolling, and focus.
function M.save_layout()
  local current_win = vim.api.nvim_get_current_win()
  local origin = vim.api.nvim_get_current_buf()
  local views = {}
  for _, win in pairs(M.layout_wins()) do
    views[win] = {
      buf = vim.api.nvim_win_get_buf(win),
      view = vim.api.nvim_win_call(win, vim.fn.winsaveview),
    }
  end
  local function owns(win, buf)
    return vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == buf
  end
  return function()
    -- A split can outlive its buffer. Names can change and two splits can
    -- show the same buffer with different views, so compare both handles.
    for win, saved in pairs(views) do
      if owns(win, saved.buf) and vim.bo[saved.buf].buftype ~= "terminal" then
        vim.api.nvim_win_call(win, function()
          vim.fn.winrestview(saved.view)
        end)
      end
    end
    views = {}
    if owns(current_win, origin) then
      vim.api.nvim_set_current_win(current_win)
    end
  end
end

return M
