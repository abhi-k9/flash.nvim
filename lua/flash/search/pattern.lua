local Util = require("flash.util")

---@class Flash.Pattern
---@field pattern string Input as typed, including any trailing trigger.
---@field length number Number of characters in the input, including the trigger
---@field search string Vim regex used to find matches.
---@field skip string Vim regex the labeler extends to test whether a key can continue the input.
---@field trigger string
---@field mode Flash.Pattern.Mode
---@operator call:string Returns the input pattern
local M = {}
M.__index = M

---@alias Flash.Pattern.Mode "exact" | "fuzzy" | "search" | (fun(input:string):string,string?)

---@param pattern string
---@param mode Flash.Pattern.Mode
---@param trigger string
function M.new(pattern, mode, trigger)
  local self = setmetatable({}, M)
  self.mode = mode
  self.trigger = trigger or ""
  self:set(pattern or "")
  return self
end

function M:__eq(other)
  return other and other.pattern == self.pattern and other.mode == self.mode
end

function M:clone()
  -- A custom mode may be expensive or depend on editor state. Copy the
  -- computed regexes instead of calling it again to build a cache snapshot.
  return vim.deepcopy(self)
end

function M:empty()
  return self.pattern == ""
end

---@param pattern string
---@return boolean unchanged True if the input was already set.
function M:set(pattern)
  if pattern ~= self.pattern then
    self.pattern = pattern
    self.length = vim.fn.strchars(pattern)
    if pattern == "" then
      self.search = ""
      self.skip = ""
    else
      if self.trigger ~= "" and vim.endswith(pattern, self.trigger) then
        pattern = pattern:sub(1, -#self.trigger - 1)
      end
      self.search, self.skip = M._get(pattern, self.mode)
    end
    return false
  end
  return true
end

---@param char string
function M:extend(char)
  if char == Util.BS then
    return vim.fn.strcharpart(self.pattern, 0, self.length - 1)
  end
  return self.pattern .. char
end

---@return string the input pattern
function M:__call()
  return self.pattern
end

---@param pattern string
---@param mode Flash.Pattern.Mode
---@private
function M._get(pattern, mode)
  local skip ---@type string?
  if type(mode) == "function" then
    pattern, skip = mode(pattern)
  elseif mode == "exact" then
    pattern, skip = M._exact(pattern)
  elseif mode == "fuzzy" then
    pattern, skip = M._fuzzy(pattern)
  end
  return pattern, skip or pattern
end

---@param pattern string
function M._exact(pattern)
  return "\\V" .. pattern:gsub("\\", "\\\\")
end

---@param opts? {ignorecase: boolean, whitespace:boolean}
function M._fuzzy(pattern, opts)
  opts = vim.tbl_deep_extend("force", {
    ignorecase = vim.go.ignorecase,
    whitespace = false,
  }, opts or {})

  local sep = opts.whitespace and ".\\{-}" or "\\[^\\ ]\\{-}"

  ---@param c string
  local chars = vim.tbl_map(function(c)
    return c == "\\" and "\\\\" or c
  end, vim.fn.split(pattern, "\\zs"))

  local ret = "\\V" .. table.concat(chars, sep) .. (opts.ignorecase and "\\c" or "\\C")
  -- A fuzzy match can grow across a gap. Include the gap when the labeler
  -- checks which keys could still be part of the search.
  return ret, ret .. sep
end

return M
