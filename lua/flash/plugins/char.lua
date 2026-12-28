local require = require("flash.require")

local Config = require("flash.config")
local Labeler = require("flash.labeler")
local Repeat = require("flash.repeat")
local Util = require("flash.util")

local M = {}

---@alias Flash.Char.Motion "f" | "F" | "t" | "T"
M.motion = "f" ---@type Flash.Char.Motion
M.char = nil ---@type string?
M.jumping = false
M.scroll_target = nil ---@type {win: number, buf: number, pos: number[]}?
M.state = nil ---@type Flash.State?
M.jump_labels = false

---@type table<Flash.Char.Motion, Flash.State.Config>
M.motions = {
  f = { label = { after = { 0, 0 }, before = false } },
  t = {},
  F = {
    jump = { inclusive = false },
    search = { forward = false },
    label = { after = { 0, 0 }, before = false },
  },
  T = {
    jump = { inclusive = false },
    search = { forward = false },
    label = { before = true, after = false },
  },
}

function M.new()
  local State = require("flash.state")
  local opts = Config.get({
    mode = "char",
    labeler = M.labeler,
    search = {
      multi_window = false,
      mode = M.mode(M.motion),
      max_length = 1,
    },
    prompt = {
      enabled = false,
    },
  }, M.motions[M.motion])

  -- never show the current match label
  opts.highlight.groups.current = M.motion:lower() == "f" and opts.highlight.groups.label or opts.highlight.groups.match

  -- exclude the motion labels so we can use them for next/prev
  opts.labels = opts.labels:gsub(M.motion:lower(), "")
  opts.labels = opts.labels:gsub(M.motion:upper(), "")
  return State.new(opts)
end

function M.labeler(matches, state)
  if M.jump_labels then
    if not state._labeler then
      state._labeler = Labeler.new(state)
    end
    state._labeler:update()
  else
    -- set to empty label, so that the character will just be highlighted
    for _, m in ipairs(matches) do
      m.label = ""
    end
  end
end

---@param motion Flash.Char.Motion
function M.mode(motion)
  ---@param c string
  return function(c)
    c = c:gsub("\\", "\\\\")
    local pattern ---@type string
    -- For t/T the regex checks the typed character but reports the adjacent
    -- character as the match, so the normal jump lands one character short.
    if motion == "t" then
      pattern = "\\m.\\ze\\V" .. c
    elseif motion == "T" then
      pattern = "\\V" .. c .. "\\zs\\m."
    else
      pattern = "\\V" .. c
    end
    if not Config.get("char").multi_line then
      local pos = vim.api.nvim_win_get_cursor(0)
      pattern = ("\\%%%dl"):format(pos[1]) .. pattern
    end

    return pattern
  end
end

function M.visible()
  return M.state and M.state.visible
end

-- Remember callback identity. A user may have replaced just one mode
-- since setup, or installed a buffer-local map over our global mapping.
local mappings
local modes = { "n", "x", "o" }

local function reset()
  if M.state then
    M.state:hide()
  end
  M.state, M.scroll_target, M.char = nil, nil, nil
  M.jumping = false
  vim.on_key(nil, vim.api.nvim_create_namespace("flash_char"))
  for _, mode in ipairs(modes) do
    for _, map in ipairs(vim.api.nvim_get_keymap(mode)) do
      if map.callback and mappings[map.callback] then
        vim.keymap.del(mode, map.lhs)
      end
    end
  end
  mappings = nil
end

function M.setup()
  local group = vim.api.nvim_create_augroup("flash_char", { clear = true })
  if mappings then
    reset()
  end
  if not Config.modes.char.enabled then
    vim.api.nvim_del_augroup_by_id(group)
    return
  end
  mappings = {}
  Repeat.setup()

  local keys = {}

  for k, v in pairs(Config.modes.char.keys) do
    if vim.g.mapleader ~= v and vim.g.maplocalleader ~= v then
      keys[type(k) == "number" and v or k] = v
    end
  end

  -- don't override ;, mappings if they exist
  for _, key in ipairs({ ";", "," }) do
    local mapping = vim.fn.maparg(key, "n", false, false)
    if keys[key] == key and mapping ~= "" then
      keys[key] = nil
    end
  end

  local jump_id = 0
  local char_keys = {} ---@type table<string, boolean>
  for _, key in ipairs({ "f", "F", "t", "T", ";", "," }) do
    if keys[key] then
      char_keys[vim.keycode(keys[key])] = true
      local function jump()
        -- Repeats can reuse the same state before the previous callback runs.
        jump_id = jump_id + 1
        local id = jump_id
        M.jumping = true
        M.scroll_target = nil
        local autohide = Config.get("char").autohide or vim.fn.reg_executing() ~= ""
        local win = vim.api.nvim_get_current_win()
        local buf = vim.api.nvim_win_get_buf(win)
        if Repeat.is_repeat and M.state and M.char then
          -- A line-local pattern embeds the original row. Rebuild it at
          -- the repeat location, which can also be in a different window.
          M.jump_labels = false
          M.state:hide()
          M.state = M.new()
          M.state:update({ pattern = M.char })
          M.state:jump({ count = vim.v.count1, current = M.motion:lower() == "t" })
        else
          M.jump(key)
        end
        -- Capture the destination before a scroll animation rewinds the view.
        -- Its CursorMoved events belong to this jump until it reaches `to`.
        local state = M.state
        local to = vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_cursor(win) or nil
        vim.schedule(function()
          if id ~= jump_id or state ~= M.state then
            return
          end
          M.jumping = false
          if M.state and autohide then
            M.state:hide()
          elseif M.state and M.state.visible and to and vim.api.nvim_win_is_valid(win) then
            local cur = vim.api.nvim_win_get_cursor(win)
            if cur[1] ~= to[1] or cur[2] ~= to[2] then
              M.scroll_target = { win = win, buf = buf, pos = to }
            end
          end
        end)
      end
      mappings[jump] = true
      vim.keymap.set(modes, keys[key], jump, { silent = true })
    end
  end

  vim.api.nvim_create_autocmd({ "BufLeave", "CursorMoved", "InsertEnter" }, {
    group = group,
    callback = function(event)
      if event.event == "CursorMoved" and M.scroll_target then
        local target = M.scroll_target
        if vim.api.nvim_get_current_win() == target.win and event.buf == target.buf then
          local pos = vim.api.nvim_win_get_cursor(target.win)
          if pos[1] == target.pos[1] and pos[2] == target.pos[2] then
            M.scroll_target = nil
          end
          return
        end
        M.scroll_target = nil
      end
      local hide = event.event == "InsertEnter" or not M.jumping
      if hide and M.state then
        M.scroll_target = nil
        M.state:hide()
      end
    end,
  })

  vim.on_key(function(key, typed)
    if M.state and key == Util.ESC and (vim.fn.mode() == "n" or vim.fn.mode() == "v") then
      M.scroll_target = nil
      M.state:hide()
    elseif M.scroll_target and typed ~= "" and not char_keys[key] and not key:match("^[1-9]$") then
      M.scroll_target = nil
    end
  end, vim.api.nvim_create_namespace("flash_char"))
end

function M.parse(key)
  ---@class Flash.Char.Parse
  local ret = {
    jump = M.next,
    actions = {}, ---@type table<string, fun()>
    getchar = false,
  }
  -- repeat last search when hitting the same key
  -- don't repeat when executing a macro
  if M.visible() and vim.fn.reg_executing() == "" and M.motion:lower() == key:lower() then
    ret.actions = M.actions(M.motion)
    if ret.actions[key] then
      ret.jump = ret.actions[key]
      return ret
    end
  end

  -- A fresh motion reads a new target, even when a macro uses the same
  -- motion twice before Neovim has delivered a CursorMoved event.
  if M.motions[key] then
    if M.state then
      M.state:hide()
    end
    M.motion = key
  end

  ret.actions = M.actions(M.motion)

  if M.motions[key] then
    ret.getchar = true
  else -- ;,
    ret.jump = ret.actions[key] or M.next
  end

  return ret
end

---@param motion Flash.Char.Motion
---@return table<string, fun()>
function M.actions(motion)
  local ret = Config.get("char").char_actions(motion)
  for key, value in pairs(ret) do
    ret[key] = M[value]
  end
  return ret
end

function M.jump(key)
  local previous_motion = M.motion
  local parsed = M.parse(key)
  if not M.motion then
    return
  end

  local is_op = vim.fn.mode(true):sub(1, 2) == "no"

  -- always re-calculate when not visible
  M.state = M.visible() and M.state or M.new()

  -- get a new target
  if parsed.getchar or not M.char then
    local char = M.state:get_char()
    if char then
      M.char = char
    else
      -- Keep the previous motion paired with its character for ; and ,.
      M.motion = previous_motion
      return M.state:hide()
    end
  end

  -- A fresh till motion can land on the cursor when its target is adjacent.
  -- A repeat must advance past that same match.
  M.current = M.motion:lower() == "t" and parsed.getchar

  -- update the state when needed
  if M.state.pattern:empty() then
    M.state:update({ pattern = M.char })
  end

  local jump = parsed.jump

  M.jump_labels = Config.get("char").jump_labels
  jump()
  M.state:update({ force = true })

  if M.jump_labels then
    if Config.get("char").jump.autojump and #M.state.results == 1 then
      M.state:hide()
      return M.state
    end
    parsed.actions[Util.CR] = function()
      return false
    end
    M.state:loop({
      restore = is_op,
      abort = function()
        Util.exit()
      end,
      jump_on_max_length = false,
      actions = parsed.actions,
    })
  end

  return M.state
end

M.current = false

function M.right()
  return M.state.opts.search.forward and M.next() or M.prev()
end

function M.left()
  return M.state.opts.search.forward and M.prev() or M.next()
end

function M.next()
  M.state:jump({
    count = vim.v.count1,
    forward = M.state.opts.search.forward,
    current = M.current,
  })
  M.current = false
  return true
end

function M.prev()
  M.state:jump({
    count = vim.v.count1,
    forward = not M.state.opts.search.forward,
    current = M.current,
  })
  M.current = false
  -- check if we should enable wrapping.
  if not M.state.opts.search.wrap then
    local before = M.state:find({ count = 1, forward = false })
    if before and (before.pos < M.state.pos) == M.state.opts.search.forward then
      M.state.opts.search.wrap = true
      M.state._labeler = nil
      M.state:update({ force = true })
    end
  end
  return true
end

return M
