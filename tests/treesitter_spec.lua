local Treesitter = require("flash.plugins.treesitter")
local assert = require("luassert")

describe("treesitter ranges", function()
  local buf, original
  before_each(function()
    original = vim.api.nvim_get_current_buf()
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buf)
    vim.bo[buf].filetype = "lua"
  end)

  after_each(function()
    vim.api.nvim_set_current_buf(original)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  for _, eol in ipairs({ true, false }) do
    it("keeps the empty root in the buffer with eol=" .. tostring(eol), function()
      vim.bo[buf].fixeol = false
      vim.bo[buf].eol = eol
      local root = Treesitter.get_nodes(vim.api.nvim_get_current_win())[1]
      assert.same({ 1, 0 }, root.pos)
      assert.same({ 1, 0 }, root.end_pos)
    end)
  end

  for _, pos in ipairs({ "range", "start", "end" }) do
    it("uses the requested search jump position " .. pos, function()
      vim.api.nvim_feedkeys(require("flash.util").ESC, "n", false)
      local opts = pos ~= "range" and { jump = { pos = pos } } or nil
      assert.same(pos, require("flash").treesitter_search(opts).opts.jump.pos)
    end)
  end
end)
