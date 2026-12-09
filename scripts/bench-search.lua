-- Run from a checkout: nvim --clean -l scripts/bench-search.lua dense|sparse|treesitter
-- Pass another checkout as the second argument to compare the same workload.
local workload = arg[1]
assert(workload == "dense" or workload == "sparse" or workload == "treesitter", "choose dense, sparse, or treesitter")
vim.opt.rtp:prepend(arg[2] or vim.fn.getcwd())
vim.o.lines = 24
vim.o.columns = 200
vim.wo.wrap = false

local lines = {}
if workload == "sparse" then
  for i = 1, 100000 do
    lines[i] = "local value = 1"
  end
  lines[8] = "local needle = 1"
else
  for i = 1, 80 do
    lines[i] = "local a" .. i .. " = {" .. ("needle, "):rep(16) .. "}"
  end
end
vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
vim.bo.filetype = "lua"
vim.cmd.redraw()

-- Open the regular command and leave its input loop before timing updates.
local flash = require("flash")
local command = workload == "treesitter" and flash.treesitter_search or flash.jump
vim.api.nvim_feedkeys(require("flash.util").ESC, "n", false)
local state = command({ search = { multi_window = false } })
state:show()

local samples = {}
for i = 1, 61 do
  local pattern = i % 2 == 0 and "need" or "nee"
  local start = vim.uv.hrtime()
  state:update({ pattern = pattern, check_jump = false })
  if i > 10 then
    samples[#samples + 1] = (vim.uv.hrtime() - start) / 1e6
  end
end
table.sort(samples)
print(("%s: %d results, median %.3f ms (51 updates)"):format(workload, #state.results, samples[26]))
