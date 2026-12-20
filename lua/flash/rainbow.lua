---@class Flash.Rainbow
---@field cache table<string, string>
---@field count number
---@field shade number
local M = {}

---@type table<string,true>
M.hl = {}

function M.setup()
  if M.did_setup then
    return
  end
  M.did_setup = true
  vim.api.nvim_create_autocmd("ColorScheme", {
    callback = function()
      M.hl = {}
    end,
  })
end

---@param state Flash.State
function M.new(state)
  local self = setmetatable({}, { __index = M })
  self.cache = {}
  self.count = 0
  self.shade = state.opts.label.rainbow.shade
  return self
end

---@param match Flash.Match
function M:get(match)
  local buf = vim.api.nvim_win_get_buf(match.win)
  -- Keep a range's color stable across redraws in this session. Depth
  -- distinguishes nested Treesitter nodes that start at the same byte.
  local id = match.pos:id(buf)
  if match.depth then
    id = id .. ":" .. tostring(match.depth)
  end

  if not self.cache[id] then
    self.count = self.count + 1
    self.cache[id] = M.get_color(self.count, self.shade)
  end
  return self.cache[id]
end

---@param idx number
---@param shade number
function M.get_color(idx, shade)
  M.setup()
  idx = (idx - 1) % #M.rainbow + 1
  local color = M.rainbow[idx]
  -- Config uses shades 1 through 9. The palette keys run from 100 to 900
  -- for backgrounds, with lighter and darker entries for foregrounds.
  shade = (shade or 5) * 100
  local bg = vim.tbl_get(M.colors, color, shade)
  if bg then
    local hl = "FlashColor" .. color .. shade
    if not M.hl[hl] then
      M.hl[hl] = true
      local bg_shade = shade == 500 and 950 or shade < 500 and 900 or 50
      local fg = vim.tbl_get(M.colors, color, bg_shade)
      vim.api.nvim_set_hl(0, hl, { bg = "#" .. bg, fg = "#" .. fg, bold = true })
    end
    return hl
  end
end

M.rainbow = {
  "red",
  "amber",
  "lime",
  "green",
  "teal",
  "cyan",
  "blue",
  "violet",
  "fuchsia",
  "rose",
}

M.colors = {
  red = {
    [50] = "fef2f2",
    [100] = "fee2e2",
    [200] = "fecaca",
    [300] = "fca5a5",
    [400] = "f87171",
    [500] = "ef4444",
    [600] = "dc2626",
    [700] = "b91c1c",
    [800] = "991b1b",
    [900] = "7f1d1d",
    [950] = "450a0a",
  },

  amber = {
    [50] = "fffbeb",
    [100] = "fef3c7",
    [200] = "fde68a",
    [300] = "fcd34d",
    [400] = "fbbf24",
    [500] = "f59e0b",
    [600] = "d97706",
    [700] = "b45309",
    [800] = "92400e",
    [900] = "78350f",
    [950] = "451a03",
  },

  lime = {
    [50] = "f7fee7",
    [100] = "ecfccb",
    [200] = "d9f99d",
    [300] = "bef264",
    [400] = "a3e635",
    [500] = "84cc16",
    [600] = "65a30d",
    [700] = "4d7c0f",
    [800] = "3f6212",
    [900] = "365314",
    [950] = "1a2e05",
  },

  green = {
    [50] = "f0fdf4",
    [100] = "dcfce7",
    [200] = "bbf7d0",
    [300] = "86efac",
    [400] = "4ade80",
    [500] = "22c55e",
    [600] = "16a34a",
    [700] = "15803d",
    [800] = "166534",
    [900] = "14532d",
    [950] = "052e16",
  },

  teal = {
    [50] = "f0fdfa",
    [100] = "ccfbf1",
    [200] = "99f6e4",
    [300] = "5eead4",
    [400] = "2dd4bf",
    [500] = "14b8a6",
    [600] = "0d9488",
    [700] = "0f766e",
    [800] = "115e59",
    [900] = "134e4a",
    [950] = "042f2e",
  },

  cyan = {
    [50] = "ecfeff",
    [100] = "cffafe",
    [200] = "a5f3fc",
    [300] = "67e8f9",
    [400] = "22d3ee",
    [500] = "06b6d4",
    [600] = "0891b2",
    [700] = "0e7490",
    [800] = "155e75",
    [900] = "164e63",
    [950] = "083344",
  },

  blue = {
    [50] = "eff6ff",
    [100] = "dbeafe",
    [200] = "bfdbfe",
    [300] = "93c5fd",
    [400] = "60a5fa",
    [500] = "3b82f6",
    [600] = "2563eb",
    [700] = "1d4ed8",
    [800] = "1e40af",
    [900] = "1e3a8a",
    [950] = "172554",
  },

  violet = {
    [50] = "f5f3ff",
    [100] = "ede9fe",
    [200] = "ddd6fe",
    [300] = "c4b5fd",
    [400] = "a78bfa",
    [500] = "8b5cf6",
    [600] = "7c3aed",
    [700] = "6d28d9",
    [800] = "5b21b6",
    [900] = "4c1d95",
    [950] = "2e1065",
  },

  fuchsia = {
    [50] = "fdf4ff",
    [100] = "fae8ff",
    [200] = "f5d0fe",
    [300] = "f0abfc",
    [400] = "e879f9",
    [500] = "d946ef",
    [600] = "c026d3",
    [700] = "a21caf",
    [800] = "86198f",
    [900] = "701a75",
    [950] = "4a044e",
  },

  rose = {
    [50] = "fff1f2",
    [100] = "ffe4e6",
    [200] = "fecdd3",
    [300] = "fda4af",
    [400] = "fb7185",
    [500] = "f43f5e",
    [600] = "e11d48",
    [700] = "be123c",
    [800] = "9f1239",
    [900] = "881337",
    [950] = "4c0519",
  },
}

return M
