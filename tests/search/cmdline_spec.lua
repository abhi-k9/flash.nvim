local assert = require("luassert")
local child = require("mini.test").new_child_neovim()

describe("command-line search", function()
  before_each(function()
    child.start()
    child.api.nvim_ui_attach(60, 14, { rgb = true })
    child.lua("vim.opt.rtp:prepend(...)", { vim.fn.getcwd() })
    child.lua([[
      require("flash").setup({ modes = { search = { enabled = true } } })
      vim.o.scrolloff = 0
      local lines = {}
      for i = 1, 120 do
        lines[i] = (i == 90 or i == 94 or i == 96) and "needle row" or "line"
      end
      vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    ]])
  end)

  after_each(child.stop)

  it("refreshes labels when a scroll animation finishes after the last input", function()
    child.cmd("normal! ggzt")
    child.lua([[
      local old = vim.fn.winsaveview()
      vim.api.nvim_create_autocmd("WinScrolled", {
        once = true,
        callback = function()
          local target = vim.fn.winsaveview()
          vim.fn.winrestview(old)
          vim.defer_fn(function() vim.fn.winrestview(target) end, 45)
        end,
      })
    ]])
    child.type_keys("/needle")
    assert.is_true(vim.wait(1000, function()
      local pos = child.fn.screenpos(0, 94, 7)
      return pos.row > 0 and child.fn.screenstring(pos.row, pos.col):match("^%a$") ~= nil
    end, 20))
    local pos = child.fn.screenpos(0, 94, 7)
    child.type_keys(child.fn.screenstring(pos.row, pos.col))
    assert.is_true(vim.wait(1000, function()
      return child.fn.mode() == "n" and vim.deep_equal({ 94, 0 }, child.api.nvim_win_get_cursor(0))
    end, 10))
  end)

  for _, direction in ipairs({ "/", "?" }) do
    it("accepts the displayed label after " .. direction .. " scrolls to a match", function()
      child.cmd(direction == "/" and "normal! ggzt" or "normal! Gzb")
      child.type_keys(direction, "n", "e", "e", "d", "l", "e")
      -- Read the label from the UI. Looking it up in state could miss a
      -- redraw that replaced the label between rendering and key handling.
      local pos = child.fn.screenpos(0, 94, 7)
      assert.is_true(pos.row > 0)
      local label = child.fn.screenstring(pos.row, pos.col)
      assert.matches("^%a$", label)
      child.type_keys(label)
      assert.same("n", child.fn.mode())
      assert.same({ 94, 0 }, child.api.nvim_win_get_cursor(0))
    end)
  end
end)
