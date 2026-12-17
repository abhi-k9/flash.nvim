local Hacks = require("flash.hacks")
local Pos = require("flash.search.pos")
local Util = require("flash.util")
local M = {}

-- v:register includes the implicit clipboard choice. Only an explicit
-- prefix belongs in the replay: even "" changes small-delete handling.
local function register_prefix()
  local reg = vim.v.register
  local prefix = '"' .. reg
  if reg ~= '"' and reg ~= "+" and reg ~= "*" then
    return prefix
  end
  if vim.api.nvim_eval_statusline("%S", {}).str:find(prefix, 1, true) then
    return prefix
  end
  -- With 'noshowcmd' a prefix matching the default is ambiguous. Prefer
  -- native implicit writes, but keep an explicit non-default clipboard.
  local clipboard = vim.opt.clipboard:get()
  if vim.tbl_contains(clipboard, "unnamedplus") then
    return reg == "*" and prefix or ""
  elseif vim.tbl_contains(clipboard, "unnamed") then
    return reg == "+" and prefix or ""
  end
  return reg == '"' and "" or prefix
end

---@param match Flash.Match
---@param state Flash.State
---@return Flash.Match?
function M.jump(match, state)
  -- A command-line label can outlive its window until the scheduled jump.
  if not vim.api.nvim_win_is_valid(match.win) then
    return
  end
  -- The jump-list mark clears the pending command display and count.
  local mode = vim.fn.mode(true)
  local is_op = mode:sub(1, 2) == "no"
  local replay
  if is_op and (state.opts.remote_op.motion or match.win ~= vim.api.nvim_get_current_win()) then
    local prefix = register_prefix()
    -- A Visual range is already complete. Only a new motion takes a count.
    if state.opts.jump.pos ~= "range" and state.opts.remote_op.motion ~= false and vim.v.count > 0 then
      prefix = prefix .. vim.v.count
    end
    replay = prefix .. vim.v.operator
  end
  -- add to jump list
  if state.opts.jump.jumplist then
    vim.cmd("normal! m'")
  end

  if replay then
    return M.remote_op(match, state, replay)
  end

  -- change window if needed
  if match.win ~= vim.api.nvim_get_current_win() then
    local is_visual = mode:sub(1, 1) == "v"
    if is_visual then
      -- cancel visual mode in the current window,
      -- to avoid issues with the remote window
      vim.cmd("normal! v")
    end

    vim.api.nvim_set_current_win(match.win)

    if is_visual then
      -- enable visual mode in the remote window,
      -- from its current cursor position
      vim.cmd("normal! v")
    end
  end

  M.fix_selection()
  M._jump(match, state, { op = is_op })
end

-- Flash ranges include both endpoints. Keep 'selection' inclusive until the
-- pending input has used the range, then restore the user's option.
function M.fix_selection()
  local selection = vim.go.selection
  if selection == "inclusive" then
    return
  end
  vim.go.selection = "inclusive"
  vim.schedule(function()
    vim.go.selection = selection
  end)
end

-- Cancel the pending operator and re-trigger it in the remote window.
---@param match Flash.Match
---@param state Flash.State
---@param replay string Literal register prefix, count and operator.
---@return Flash.Match?
function M.remote_op(match, state, replay)
  Util.exit()
  -- Wait for the original operator to cancel before selecting in the destination.
  vim.schedule(function()
    if not vim.api.nvim_win_is_valid(match.win) then
      return
    end
    local motion = state.opts.remote_op.motion
    if motion == nil then
      motion = match.win ~= vim.api.nvim_get_current_win()
    end

    vim.api.nvim_set_current_win(match.win)

    if state.opts.jump.pos == "range" then
      -- Keep the node's selection mode when replaying the operator.
      M._jump(match, state)
    elseif motion then
      if vim.fn.mode() == "v" then
        vim.cmd("normal! v")
      end

      vim.api.nvim_win_set_cursor(match.win, state.opts.jump.pos == "start" and match.pos or match.end_pos)

    -- otherwise, use the remote window's cursor position
    else
      local from = vim.api.nvim_win_get_cursor(match.win)
      M._jump(match, state, { op = true })
      local to = vim.api.nvim_win_get_cursor(match.win)

      -- if a range was selected, use that instead
      if vim.fn.mode() == "v" then
        vim.cmd("normal! v") -- end the selection
        from = vim.api.nvim_buf_get_mark(0, "<")
        to = vim.api.nvim_buf_get_mark(0, ">")
      end

      -- select the range for the operator
      vim.api.nvim_win_set_cursor(0, from)
      vim.cmd("normal! v")
      vim.api.nvim_win_set_cursor(0, to)
    end

    -- Scheduled callbacks can run before typeahead. Wait for the replay
    -- to start so 'selection' stays inclusive until the operator uses it.
    local ns = vim.api.nvim_create_namespace("flash_remote")
    local first = replay:sub(1, 1)
    vim.on_key(function(key, typed)
      -- A scheduled refresh can run :normal! before our queued keys.
      -- Ignore its synthetic input, but release the listener on interruption.
      if key ~= first and typed == "" and key ~= Util.ESC and key ~= vim.keycode("<C-c>") then
        return
      end
      vim.on_key(nil, ns)
      if key == first and (state.opts.jump.pos == "range" or not motion) then
        M.fix_selection()
      end
      if state.opts.remote_op.restore then
        vim.schedule(function()
          M.restore_remote(state)
        end)
      end
    end, ns)

    -- Replay literally. Deleting an operator mapping can also remove
    -- unrelated Visual or operator-pending mappings of the same key.
    vim.api.nvim_feedkeys(replay, "ni", false)
  end)
end

-- Restore window views after the remote operation ends
---@param state Flash.State
function M.restore_remote(state)
  local restore = vim.schedule_wrap(function()
    state:restore()
  end)

  -- wait till getting user input clears
  if not Hacks.mappings_enabled() then
    return Util.on_done(function()
      return Hacks.mappings_enabled()
    end, function()
      M.restore_remote(state)
    end)

  -- Polling from a scheduled check can swallow Ctrl-C while Neovim 0.12
  -- waits for a motion. Recheck after the transition, including changes
  -- that enter Insert mode or motions that switch forced motion type.
  elseif vim.fn.mode(true):sub(1, 2) == "no" then
    vim.api.nvim_create_autocmd("ModeChanged", {
      pattern = "no*:*",
      once = true,
      callback = vim.schedule_wrap(function()
        M.restore_remote(state)
      end),
    })

  -- restore after making edits
  elseif vim.fn.mode() == "i" and vim.v.operator == "c" then
    vim.api.nvim_create_autocmd("InsertLeave", {
      once = true,
      callback = restore,
    })
  else
    restore()
  end
end

-- Performs the actual jump in the current window,
-- taking operator-pending mode into account.
---@param match Flash.Match
---@param state Flash.State
---@param opts? {op:boolean}
---@return Flash.Match?
function M._jump(match, state, opts)
  opts = opts or {}
  M.open_folds(match)
  -- select range
  if state.opts.jump.pos == "range" then
    local mode = vim.fn.mode()
    if mode == "v" or mode == "V" or mode == "\22" then
      vim.cmd("normal! " .. Util.ESC)
    end
    vim.api.nvim_win_set_cursor(match.win, match.pos)
    vim.cmd(match.linewise and "normal! V" or "normal! v")
    vim.api.nvim_win_set_cursor(match.win, match.end_pos)
  else
    local pos = state.opts.jump.pos == "start" and match.pos or match.end_pos

    if opts.op then
      -- fix inclusive/exclusive
      -- default is exclusive
      if state.opts.jump.inclusive ~= false then
        vim.cmd("normal! v")
      end
    end
    local current = Pos(match.win)
    local offset = state.opts.jump.offset

    if not offset and state.opts.jump.pos == "end" and pos < current then
      offset = 1
    end

    pos = Pos(require("flash.util").offset_pos(vim.api.nvim_win_get_buf(match.win), pos, { 0, offset or 0 }))
    pos[2] = math.max(0, pos[2])

    vim.api.nvim_win_set_cursor(match.win, pos)
  end
end

---@param match Flash.Match
function M.open_folds(match)
  local cursor = vim.api.nvim_win_get_cursor(match.win)
  local from = match.pos[1]
  local to = match.end_pos[1]
  local is_visual = vim.fn.mode(true):find("v")
  local opened = false
  for line = from, to do
    if vim.fn.foldclosed(line) ~= -1 then
      vim.api.nvim_win_set_cursor(match.win, { line, 0 })
      vim.cmd("normal! zO")
      opened = true
    end
  end
  if opened then
    vim.api.nvim_win_set_cursor(match.win, cursor)
    if is_visual then
      vim.cmd("normal! v")
    end
  end
end

---@param state Flash.State
function M.on_jump(state)
  -- Writing the search register can reset the direction used by n/N.
  local sf = vim.v.searchforward
  if state.opts.jump.register then
    vim.fn.setreg("/", state.pattern.search)
  end
  vim.v.searchforward = sf

  -- add the real search pattern to the history
  if state.opts.jump.history then
    vim.fn.histadd("search", state.pattern.search)
  end

  -- clear the highlight
  if state.opts.jump.nohlsearch then
    vim.cmd.nohlsearch()
  elseif state.opts.jump.register then
    -- this will show the search matches again
    vim.cmd("set hlsearch")
  end
end

return M
