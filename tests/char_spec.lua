local Char = require("flash.plugins.char")
local assert = require("luassert")
require("flash").setup()
local set = dofile("tests/buffer.lua")

describe("char", function()
  before_each(function()
    set("abc_xyz", { 1, 3 })
    local state = require("flash.plugins.char").state
    if state then
      state:hide()
    end
  end)

  local function get()
    return table.concat(vim.api.nvim_buf_get_lines(1, 0, -1, false), "\n")
  end

  -- Both passes start on the underscore. :normal! uses Neovim's native
  -- motions and :normal uses Flash's mappings.
  local tests = {
    -- f
    { motion = "dfx", result = "abcyz" },
    { motion = "dfz", result = "abc" },
    { motion = "df_", result = "abc_xyz" },
    { motion = "dfa", result = "abc_xyz" },
    -- t
    { motion = "dtx", result = "abcxyz" },
    { motion = "dtz", result = "abcz" },
    { motion = "dt_", result = "abc_xyz" },
    { motion = "dta", result = "abc_xyz" },
    -- F
    { motion = "dFa", result = "_xyz" },
    { motion = "dFc", result = "ab_xyz" },
    { motion = "dF_", result = "abc_xyz" },
    { motion = "dFx", result = "abc_xyz" },
    -- T
    { motion = "dTa", result = "a_xyz" },
    { motion = "dTc", result = "abc_xyz" },
    { motion = "dT_", result = "abc_xyz" },
    { motion = "dTx", result = "abc_xyz" },
  }

  for _, test in ipairs(tests) do
    it("works with " .. test.motion, function()
      vim.cmd("norm! " .. test.motion)
      assert.same(test.result, get())
    end)
  end
  for _, test in ipairs(tests) do
    it("works with " .. test.motion .. " (flash)", function()
      vim.cmd("norm " .. test.motion)
      assert.same(test.result, get())
    end)
  end

  -- Use the native delete as the expected result for every count, cursor
  -- position, and target character in the matrix.
  local input = "abcd1abcd2abcd"
  for _, motion in ipairs({ "f", "t", "F", "T" }) do
    for col = 0, #input - 1 do
      for count = -1, 3 do
        count = count == -1 and "" or count
        for _, char in ipairs({ "a", "b", "c", "d" }) do
          local cmd = count .. "d" .. motion .. char
          local pos = { 1, col }
          it("works with " .. cmd .. " at " .. col, function()
            set(input, pos)
            vim.cmd("norm! " .. cmd)
            local ret = get()
            set(input, pos)
            if Char.state then
              Char.state:hide()
            end
            vim.cmd("norm " .. cmd)
            assert.same(ret, get())
          end)
        end
      end
    end
  end

  it("repeats the previous find after cancelling a backward till", function()
    set("ax b x")
    vim.api.nvim_feedkeys("fx", "mx", false)
    assert.same({ 1, 1 }, vim.api.nvim_win_get_cursor(0))
    vim.api.nvim_feedkeys(vim.keycode("T<Esc>"), "mx", false)
    assert.is_false(Char.visible())
    vim.api.nvim_feedkeys(";", "mx", false)
    assert.same({ 1, 5 }, vim.api.nvim_win_get_cursor(0))
  end)

  it("uses each target character in a macro with two till motions", function()
    set("aa: bb; cc: dd;")
    local previous = vim.fn.getreginfo("q")
    vim.fn.setreg("q", "0dt:Wdt;")
    vim.cmd("normal @q")
    vim.fn.setreg("q", previous)
    assert.same(": ; cc: dd;", get())
  end)

  it("repeats a line-local delete on a different line", function()
    local child = require("mini.test").new_child_neovim()
    child.start()
    child.lua("vim.opt.rtp:prepend(...)", { vim.fn.getcwd() })
    child.lua('require("flash").setup({ modes = { char = { multi_line = false } } })')
    child.api.nvim_buf_set_lines(0, 0, -1, false, { "aa: bb", "xx: yy", "zz: ww" })
    child.type_keys("df:")
    child.type_keys("j0.")
    local lines = child.api.nvim_buf_get_lines(0, 0, -1, false)
    child.stop()
    assert.same({ " bb", " yy", "zz: ww" }, lines)
  end)

  describe("smooth scroll", function()
    local function setup_multiline()
      local lines = {}
      for i = 1, 200 do
        lines[i] = "."
      end
      lines[1] = "start"
      for _, row in ipairs({ 2, 4, 150, 190 }) do
        lines[row] = "q"
      end
      vim.api.nvim_buf_set_lines(1, 0, -1, false, lines)
      vim.api.nvim_win_set_cursor(0, { 1, 0 })
    end

    it("does not mistake a second jump in the same batch for a scroll rewind", function()
      setup_multiline()
      vim.api.nvim_feedkeys("fqf", "mx", false)
      assert.same({ 4, 0 }, vim.api.nvim_win_get_cursor(0))
      assert.is_true(vim.wait(500, function()
        return not Char.jumping
      end))
      assert.is_nil(Char.scroll_target)
      vim.api.nvim_win_set_cursor(0, { 5, 0 })
      vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 1 })
      assert.is_false(Char.visible())
    end)

    it("keeps char mode active during smooth scroll animation to target", function()
      setup_multiline()
      -- Simulate a smooth-scroll plugin that rewinds the cursor before vim.schedule runs
      vim.api.nvim_feedkeys("fq", "mx", false)
      vim.wait(20, function()
        return false
      end)
      assert.is_true(Char.visible())
      assert.same({ 2, 0 }, vim.api.nvim_win_get_cursor(0))

      -- Jump to line 4, then jump to line 150 with a simulated rewind before vim.schedule
      vim.api.nvim_feedkeys("f", "mx", false)
      vim.wait(20, function()
        return false
      end)
      assert.same({ 4, 0 }, vim.api.nvim_win_get_cursor(0))

      vim.api.nvim_feedkeys("f", "mx", false)
      assert.same({ 150, 0 }, vim.api.nvim_win_get_cursor(0))
      -- Simulate a smooth-scroll plugin rewinding the cursor during WinScrolled before vim.schedule runs
      vim.api.nvim_win_set_cursor(0, { 4, 0 })
      vim.wait(20, function()
        return false
      end)

      assert.is_true(Char.visible())
      assert.is_not_nil(Char.scroll_target)

      -- Simulate intermediate animation ticks firing CursorMoved
      for _, row in ipairs({ 20, 60, 110 }) do
        vim.api.nvim_win_set_cursor(0, { row, 0 })
        vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 1 })
        assert.is_true(Char.visible())
      end

      -- Final tick lands at target { 150, 0 }
      vim.api.nvim_win_set_cursor(0, { 150, 0 })
      vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 1 })
      assert.is_true(Char.visible())
      assert.is_nil(Char.scroll_target)

      -- Pressing f now repeats to line 190 without prompting for a new char
      vim.api.nvim_feedkeys("f", "mx", false)
      vim.wait(20, function()
        return false
      end)
      assert.same({ 190, 0 }, vim.api.nvim_win_get_cursor(0))
      assert.is_true(Char.visible())

      -- Subsequent non-flash CursorMoved hides char mode normally
      vim.api.nvim_win_set_cursor(0, { 191, 0 })
      vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 1 })
      assert.is_false(Char.visible())
    end)

    it("hides char mode when user moves cursor mid-animation", function()
      setup_multiline()
      vim.api.nvim_feedkeys("fq", "mx", false)
      vim.wait(20, function()
        return false
      end)

      vim.api.nvim_feedkeys("f", "mx", false)
      assert.same({ 4, 0 }, vim.api.nvim_win_get_cursor(0))
      -- Simulate smooth-scroll rewind before vim.schedule runs
      vim.api.nvim_win_set_cursor(0, { 2, 0 })
      vim.wait(20, function()
        return false
      end)

      assert.is_true(Char.visible())
      assert.is_not_nil(Char.scroll_target)

      -- User presses j mid-animation
      vim.api.nvim_feedkeys("j", "tx", false)
      vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 1 })
      assert.is_nil(Char.scroll_target)
      assert.is_false(Char.visible())
    end)
  end)
end)
