local api = vim.api
local CTRL_C = vim.keycode("<C-c>")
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

-- The match belongs to the exact text seen by the matcher. Keep its cache
-- snapshot across callbacks, rather than looking up a fresh buffer by window.
---@param snapshot Flash.State.Window?
local function fresh(snapshot)
  return snapshot
    and api.nvim_win_is_valid(snapshot.win)
    and api.nvim_win_get_buf(snapshot.win) == snapshot.buf
    and api.nvim_buf_get_changedtick(snapshot.buf) == snapshot.changedtick
end

---@param match Flash.Match
---@param state Flash.State
---@return Flash.Match?
function M.jump(match, state)
  -- The jump-list mark clears the pending command display and count.
  local mode = vim.fn.mode(true)
  local is_op = mode:sub(1, 2) == "no"
  local snapshot = state.window_labels and state.cache:get(match.win)
  local replay
  if is_op and (state.opts.remote_op.motion or match.win ~= vim.api.nvim_get_current_win()) then
    replay = { register = register_prefix(), operator = vim.v.operator }
    -- A Visual range is already complete. Only a new motion takes a count.
    if state.opts.jump.pos ~= "range" and state.opts.remote_op.motion ~= false and vim.v.count > 0 then
      replay.count = vim.v.count
    end
  elseif not api.nvim_win_is_valid(match.win) or (snapshot and not fresh(snapshot)) then
    -- Remote operators must still unwind the original pending command.
    return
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
    -- WinEnter can close the split or replace its buffer synchronously.
    if snapshot and (api.nvim_get_current_win() ~= match.win or not fresh(snapshot)) then
      return
    end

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

---@param match Flash.Match
---@param state Flash.State
---@param motion boolean
local function position(match, state, motion)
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
end

---@class Flash.RemoteReplay
---@field register string Explicit register prefix or an empty string.
---@field count? number Only when waiting for a new motion.
---@field operator string

-- An on_key listener sees keys even if another listener discards them.
-- Check what Neovim actually parsed before accepting the operator.
---@param replay Flash.RemoteReplay
local function prefix_matches(replay)
  return (replay.register == "" or vim.v.register == replay.register:sub(2))
    and (not replay.count or vim.v.count == replay.count)
end

-- Only one native operator can be pending. A scheduled callback from an
-- earlier operation must never restore over a newer one.
local active

---@param match Flash.Match
---@param state Flash.State
---@param replay Flash.RemoteReplay
function M.remote_op(match, state, replay)
  local target = state.cache:get(match.win)
  local origin, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  local operator = replay.operator
  local motion = state.opts.remote_op.motion
  if motion == nil then
    motion = match.win ~= origin
  end
  local visual = state.opts.jump.pos == "range" or not motion
  local restore = state.opts.remote_op.restore and state.restore_windows
  local ns = api.nvim_create_namespace("flash_remote")
  local observer, cursor
  local phase, cancelled = "replay", false
  local queued = vim.fn.getchar(1) ~= 0

  -- Once a change starts inserting, it has already edited the buffer.
  -- The window and buffer must still match, but changedtick may advance.
  local function owns_target()
    return api.nvim_get_current_win() == match.win
      and api.nvim_get_current_buf() == target.buf
      and (phase == "insert" or api.nvim_buf_get_changedtick(target.buf) == target.changedtick)
  end

  local function finish(abandon)
    if active ~= finish then
      return
    end
    active = nil
    if observer then
      vim.on_key(nil, ns)
      api.nvim_del_autocmd(observer)
    end
    if not abandon and restore and api.nvim_get_current_win() == match.win then
      restore()
    end
  end

  if active then
    active(true)
  end
  active = finish

  -- Put Escape ahead of any motion bytes that are still in typeahead.
  local function cancel()
    if not cancelled then
      cancelled = true
      api.nvim_feedkeys(Util.ESC, "ni", false)
    end
  end

  -- WinEnter can run inside nvim_win_call() for a different split. Wait
  -- until the callback returns before deciding who now owns the operator.
  local function check()
    if active ~= finish then
      return
    end
    local mode = vim.fn.mode(1)
    if mode:sub(1, 2) == "no" or (phase == "insert" and mode:sub(1, 1) == "i") then
      if vim.v.operator ~= operator then
        finish(true)
      elseif not owns_target() then
        cancel()
      end
    elseif vim.fn.state("o") == "" then
      finish(mode ~= "n")
    end
  end

  local function abort()
    local normal = vim.fn.mode(1) == "n"
    -- Only interrupt existing typeahead. A queued "iw" must not turn
    -- into Insert followed by literal text after losing its operator.
    local interrupt = normal and queued and vim.fn.getchar(1) ~= 0
    finish(not normal)
    if interrupt then
      api.nvim_input("<C-c>")
    end
  end

  local function play()
    if active ~= finish then
      return
    end
    local mode = vim.fn.mode(1)
    local expected = visual and (match.linewise and "V" or "v") or "n"
    if not owns_target() or mode ~= expected or not vim.deep_equal(cursor, api.nvim_win_get_cursor(0)) then
      return abort()
    end

    local prefix = replay.register .. (replay.count or "")
    local keys = prefix .. operator
    local next_byte = 1
    -- If a listener discards the final key, Neovim can block inside a
    -- count without processing scheduled callbacks. With no motion already
    -- queued, leave an Escape behind the prefix. Remove it as soon as the
    -- operator enters its expected mode, before it can consume the motion.
    local escape = #keys > 1 and vim.fn.getchar(1) == 0
    -- ModeChanged catches Ctrl-C (which skips InsertLeave). SafeState
    -- also releases the guard if Neovim discards a prefix before replay.
    observer = api.nvim_create_autocmd({ "ModeChanged", "WinEnter", "BufEnter", "TextChanged", "SafeState" }, {
      callback = function(ev)
        if ev.event == "SafeState" then
          -- Scheduling work from every SafeState would wake the idle
          -- editor again and again during Insert mode.
          if phase == "replay" then
            vim.schedule(function()
              finish(vim.fn.mode(1) ~= "n")
            end)
          end
          return
        elseif ev.event == "ModeChanged" then
          local new_mode = vim.v.event.new_mode
          if new_mode:sub(1, 2) == "no" then
            phase = "motion"
          elseif new_mode:sub(1, 1) == "i" and operator == "c" then
            phase = "insert"
          elseif new_mode == "n" then
            phase = "done"
          end
          -- In Neovim 0.12, getchar() also calls on_key. Advance the
          -- phase first so our own Escape cannot cancel a valid replay.
          if escape and next_byte > #keys then
            escape = false
            if vim.fn.getchar(1) == Util.ESC:byte() then
              vim.fn.getchar(0)
            end
          end
        end
        vim.schedule(check)
      end,
    })

    -- Validate keys after mapping expansion, before Neovim uses them.
    vim.on_key(function(key, typed)
      if key == Util.ESC or key == CTRL_C then
        if phase == "replay" then
          cancelled = true
        end
        return
      end
      if cancelled then
        return ""
      end
      -- A Lua text object may use :normal! while the operator is still
      -- pending. Only transfer the next command after the operator ends.
      if phase == "done" and vim.fn.mode(1) == "n" and vim.fn.state("o") == "" then
        finish()
        return
      end
      if phase == "motion" and vim.v.operator ~= operator then
        finish(true)
        return
      end
      -- This also covers :noautocmd switches and keys already in the
      -- queue when a callback replaces the buffer.
      if not owns_target() then
        cancel()
        return ""
      end
      if phase == "replay" then
        -- A UI refresh can use :normal! to toggle Visual/Select before
        -- typeahead. Only enforce the byte sequence once our keys start.
        if next_byte == 1 and typed == "" and key ~= keys:sub(1, 1) then
          return
        end
        -- A consumed or interrupted prefix must not leave its suffix to
        -- run as a fresh command. Only the motion can be remapped.
        if vim.fn.mode(1) ~= expected or typed ~= "" or key ~= keys:sub(next_byte, next_byte) then
          cancel()
          return ""
        end
        if next_byte == #prefix + 1 and not prefix_matches(replay) then
          cancel()
          return ""
        end
        -- A scheduled reset before replay would truncate exclusive selections.
        if visual and next_byte == 1 then
          M.fix_selection()
        end
        next_byte = next_byte + 1
      end
    end, ns)
    api.nvim_feedkeys(keys .. (escape and Util.ESC or ""), "ni", false)
  end

  -- :feedkeys with 'x' drains all typeahead, including a motion already
  -- typed after the label. Keep its remapping and macro flags intact.
  if queued then
    vim.fn.inputsave()
  end
  Util.exit()
  vim.schedule(function()
    if queued then
      vim.fn.inputrestore()
    end
    if active ~= finish then
      return
    end
    if api.nvim_get_current_win() ~= origin or api.nvim_get_current_buf() ~= buf or vim.fn.mode(1) ~= "n" then
      return abort()
    end
    if not fresh(target) then
      return abort()
    end
    api.nvim_set_current_win(match.win)
    if not owns_target() or vim.fn.mode(1) ~= "n" then
      return abort()
    end
    position(match, state, motion)
    cursor = api.nvim_win_get_cursor(0)
    -- A WinEnter or Visual-mode callback can schedule another switch.
    -- Let it run before queuing even the register or count.
    vim.schedule(play)
  end)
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
    local buf = api.nvim_win_get_buf(match.win)
    api.nvim_win_set_cursor(match.win, match.pos)
    vim.cmd(match.linewise and "normal! V" or "normal! v")
    -- A ModeChanged callback can replace or close the split synchronously.
    if api.nvim_get_current_win() == match.win and api.nvim_get_current_buf() == buf then
      api.nvim_win_set_cursor(match.win, match.end_pos)
    end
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

    pos = Pos(Util.offset_pos(vim.api.nvim_win_get_buf(match.win), pos, { 0, offset or 0 }))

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
