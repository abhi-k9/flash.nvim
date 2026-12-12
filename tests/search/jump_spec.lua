local Jump = require("flash.jump")
local Pos = require("flash.search.pos")
local State = require("flash.state")
local assert = require("luassert")

describe("jump", function()
  local function set(text, pos)
    local lines = vim.split(vim.trim(text), "\n")
    lines = vim.tbl_map(function(line)
      return vim.trim(line)
    end, lines)
    if vim.fn.mode() == "v" then
      vim.cmd("normal! v")
    end
    vim.api.nvim_buf_set_lines(1, 0, -1, false, lines)
    vim.api.nvim_win_set_cursor(0, pos or { 1, 0 })
  end

  ---@param match Flash.Match
  ---@param opts? Flash.State.Config
  local function jump(match, opts)
    match.win = vim.api.nvim_get_current_win()
    local state = State.new(opts)
    Jump.jump(match, state)
  end

  before_each(function()
    vim.opt.ignorecase = true
    vim.opt.smartcase = true
    vim.api.nvim_buf_set_lines(0, 0, -1, false, {})
    set([[
      line1 foo
      line2 foo
      line3 foo
    ]])
  end)

  it("jumps to start", function()
    local match = {
      pos = Pos({ 1, 6 }),
      end_pos = Pos({ 1, 8 }),
    }
    jump(match)
    assert.same({ 1, 6 }, vim.api.nvim_win_get_cursor(0))
  end)

  it("selects to start", function()
    assert.same({ 1, 0 }, vim.api.nvim_win_get_cursor(0))
    local match = {
      pos = Pos({ 1, 6 }),
      end_pos = Pos({ 1, 8 }),
    }

    assert.same("n", vim.fn.mode())
    vim.cmd("normal! v")
    jump(match, { jump = { pos = "start", inclusive = false } })
    assert.same("v", vim.fn.mode())
    vim.cmd("normal! v")

    assert.same({ 1, 6 }, vim.api.nvim_win_get_cursor(0))
    assert.same({ 1, 0 }, vim.api.nvim_buf_get_mark(0, "<"))
    assert.same({ 1, 6 }, vim.api.nvim_buf_get_mark(0, ">"))
  end)

  it("restores surviving views if the origin closed during a jump", function()
    local win = vim.api.nvim_get_current_win()
    vim.cmd("new")
    local restore = require("flash.util").save_layout()
    vim.api.nvim_win_close(0, true)
    vim.api.nvim_win_set_cursor(win, { 2, 0 })
    restore()
    assert.same({ 1, 0 }, vim.api.nvim_win_get_cursor(win))
  end)

  it("does not jump when match.win is invalid", function()
    local cursor = vim.api.nvim_win_get_cursor(0)
    local closed = vim.api.nvim_open_win(vim.api.nvim_create_buf(false, true), false, {
      relative = "editor",
      row = 0,
      col = 0,
      width = 5,
      height = 1,
      style = "minimal",
    })
    vim.api.nvim_win_close(closed, true)

    local match = { win = closed, pos = Pos({ 1, 6 }), end_pos = Pos({ 1, 8 }) }
    assert.has_no.errors(function()
      Jump.jump(match, State.new())
    end)
    assert.same(cursor, vim.api.nvim_win_get_cursor(0))
  end)
end)

describe("remote operators", function()
  local child = require("mini.test").new_child_neovim()
  before_each(function()
    child.start()
    child.api.nvim_ui_attach(60, 16, { rgb = true })
    child.lua("vim.opt.rtp:prepend(...)", { vim.fn.getcwd() })
    child.api.nvim_buf_set_lines(0, 0, -1, false, { "foo bar" })
    child.lua([[
      require("flash").setup({})
      vim.o.selection = "exclusive"
      vim.keymap.set("n", "y", "y")
      vim.keymap.set("x", "y", "<Nop>")
      vim.keymap.set("o", "y", "iw")
      vim.keymap.set("o", "r", function()
        require("flash").remote({ remote_op = { restore = vim.g.restore }, jump = { pos = "range" } })
      end)
    ]])
    child.cmd("new")
  end)
  after_each(child.stop)

  it("waits for a mapped text object and the end of a remote change", function()
    local origin = child.api.nvim_get_current_win()
    child.lua([[
      vim.keymap.set("o", "r", function() require("flash").remote() end)
      vim.keymap.set("o", "Q", "iw")
    ]])
    child.type_keys("crfo")
    local label = child.lua('return require("flash.repeat")._states.jump.results[1].label')
    child.type_keys(label)
    assert.same("no", child.fn.mode(1))
    child.type_keys("Q", "done")
    assert.same("i", child.fn.mode())
    assert.same("done bar", child.api.nvim_get_current_line())
    child.type_keys("<Esc>")
    assert.same(origin, child.api.nvim_get_current_win())
  end)

  for _, restore in ipairs({ true, false }) do
    it("preserves operator mappings with restore=" .. tostring(restore), function()
      child.g.restore = restore
      local origin = child.api.nvim_get_current_win()
      child.type_keys('"ayrfo')
      local label = child.lua('return require("flash.repeat")._states.jump.results[1].label')
      child.type_keys(label)
      assert.same("fo", child.fn.getreg("a"))
      assert.same("exclusive", child.o.selection)
      assert.same(restore, child.api.nvim_get_current_win() == origin)
      assert.same("y", child.fn.maparg("y", "n"))
      assert.same("<Nop>", child.fn.maparg("y", "x"))
      assert.same("iw", child.fn.maparg("y", "o"))
    end)
  end
end)
