-- scripts/test supplies the three pinned runtimes before any spec paths.
for _ = 1, 3 do
  vim.opt.rtp:prepend(table.remove(arg, 1))
end
vim.opt.rtp:prepend(vim.fn.getcwd())
require("flash").setup()

local files = #arg > 0 and arg or vim.fn.globpath("tests", "**/*_spec.lua", true, true)
assert(#files > 0, "No Flash specs found")
for _, file in ipairs(files) do
  assert(vim.fn.filereadable(file) == 1 and file:match("_spec%.lua$"), "Expected a *_spec.lua file: " .. file)
end

local test = require("mini.test")
test.setup({
  collect = {
    find_files = function()
      return files
    end,
  },
})
test.run()
