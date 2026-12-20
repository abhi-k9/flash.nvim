local Pos = require("flash.search.pos")

local M = {}

---@type ffi.namespace*
local C
local incsearch_state = {}
-- Neovim 0.13 moved the last match bounds into a C struct. Keep both ABI
-- layouts here so the matcher and the incsearch save/restore path agree.
local new_search_state = vim.fn.has("nvim-0.13") == 1

local function _ffi()
  if not C then
    local ffi = require("ffi")
    if new_search_state then
      ffi.cdef([[
        typedef struct {
          bool hl_match;
          int32_t match_lines;
          int32_t match_endcol;
          int32_t first_line;
          int32_t last_line;
          bool no_smartcase;
          int cmdlen;
          bool no_hlsearch;
        } SearchState;
        SearchState Search;
      ]])
    else
      ffi.cdef([[
        int search_match_endcol;
        unsigned int search_match_lines;
      ]])
    end
    C = ffi.C
  end
  return C
end

local function _get_search_state()
  _ffi()
  if new_search_state then
    return C.Search.match_lines, C.Search.match_endcol
  end
  return C.search_match_lines, C.search_match_endcol
end

local function _set_search_state(lines, endcol)
  _ffi()
  if new_search_state then
    C.Search.match_lines, C.Search.match_endcol = lines, endcol
  else
    C.search_match_lines, C.search_match_endcol = lines, endcol
  end
end

---@private
---@param from Pos
function M.get_end_pos(from)
  local match_lines, match_endcol = _get_search_state()
  local row = from[1] + match_lines
  if match_lines > 0 and match_endcol == 0 then
    -- A trailing newline belongs to the preceding line. At EOF the next
    -- row is virtual and has no line text to index.
    local previous = vim.api.nvim_buf_get_lines(0, row - 2, row - 1, false)[1]
    return Pos({ row - 1, #previous })
  end
  if match_lines == 0 and match_endcol <= from[2] then
    -- A zero-width match has no last byte before its exclusive end.
    return Pos({ row, from[2] })
  end
  local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1]
  local col = match_endcol - 1
  -- Avoid two scans from the start of the line for single-byte endings.
  -- For UTF-8, anchor the endpoint at the base character, including when
  -- the last bytes belong to a combining mark.
  if (line:byte(match_endcol) or 0) >= 128 then
    col = vim.fn.byteidx(line, vim.fn.charidx(line, col))
  end
  return Pos({ row, col })
end

function M.save_incsearch_state()
  incsearch_state.match_lines, incsearch_state.match_endcol = _get_search_state()
end

function M.restore_incsearch_state()
  _set_search_state(incsearch_state.match_lines, incsearch_state.match_endcol)
end

return M
