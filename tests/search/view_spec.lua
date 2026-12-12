local Search = require("flash.search")
local State = require("flash.state")

describe("search.view", function()
  before_each(function()
    vim.opt.ignorecase = true
    vim.opt.smartcase = true
    vim.api.nvim_buf_set_lines(1, 0, -1, false, {})
  end)

  local function get_matches(pattern)
    local state = State.new({ pattern = pattern, search = {
      mode = "search",
    } })
    local win = vim.api.nvim_get_current_win()
    local search = Search.new(win, state)
    return search:get()
  end

  local function set(text, pos)
    local lines = vim.split(vim.trim(text), "\n")
    lines = vim.tbl_map(function(line)
      return vim.trim(line)
    end, lines)
    vim.api.nvim_buf_set_lines(1, 0, -1, false, lines)
    vim.api.nvim_win_set_cursor(0, pos or { 1, 0 })
  end

  it("drops matches and clears marks when a floating window closes", function()
    set("one")
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "one" })
    local win = vim.api.nvim_open_win(buf, false, { relative = "editor", row = 1, col = 1, width = 12, height = 2 })
    local state = State.new({ ns = "flash_views", pattern = "one" })
    local previous = #state.results
    local marks = vim.api.nvim_buf_get_extmarks(buf, state.ns, 0, -1, { details = true })
    local groups = {}
    for _, mark in ipairs(marks) do
      if mark[4].hl_group then
        groups[mark[4].hl_group] = true
      end
    end
    vim.api.nvim_win_close(win, true)
    state:update()
    local remaining = vim.api.nvim_buf_get_extmarks(buf, state.ns, 0, -1, {})
    state:hide()
    vim.api.nvim_buf_delete(buf, { force = true })
    assert.same(2, previous)
    -- The origin and the float contain a match at the same coordinates.
    assert.is_true(groups.FlashMatch)
    assert.is_nil(groups.FlashCurrent)
    assert.same({}, remaining)
    assert.same(1, #state.results)
    assert.is_nil(state.cache:get(win))
  end)

  it("reuses matches when another session changes its pattern", function()
    set("one two")
    local scans = 0
    local first = State.new({
      ns = "flash_first",
      matcher = function()
        scans = scans + 1
        return { { pos = { 1, 0 }, end_pos = { 1, 2 } } }
      end,
    })
    local second = State.new({ ns = "flash_second", pattern = "two" })
    second:update({ pattern = "one" })
    first:update({ force = true })
    first:hide()
    second:hide()
    assert.same(1, scans)
  end)

  it("runs a custom search mode once per change of input", function()
    set("one two")
    local calls = {}
    local state = State.new({
      search = {
        mode = function(pattern)
          calls[#calls + 1] = pattern
          return pattern
        end,
      },
    })
    state:update({ pattern = "o" })
    state:update({ pattern = "on", check_jump = false })
    state:update({ force = true })
    state:hide()
    assert.same({ "o", "on" }, calls)
  end)

  it("finds matches", function()
    set([[
      foobar
      line1
      line2
    ]])

    local matches = get_matches("line")
    assert.same({
      { win = 1000, pos = { 2, 0 }, end_pos = { 2, 3 } },
      { win = 1000, pos = { 3, 0 }, end_pos = { 3, 3 } },
    }, matches)
  end)

  it("finds multi matches on same line", function()
    set([[
      foobar foobar
      line1
      lineFoo
    ]])

    local matches = get_matches("foo")
    assert.same({
      { win = 1000, pos = { 1, 0 }, end_pos = { 1, 2 } },
      { win = 1000, pos = { 1, 7 }, end_pos = { 1, 9 } },
      { win = 1000, pos = { 3, 4 }, end_pos = { 3, 6 } },
    }, matches)
  end)

  it("deals with case", function()
    set([[
      foobar
      Line1
      line2
    ]])

    local matches = get_matches("line")
    assert.same({
      { win = 1000, pos = { 2, 0 }, end_pos = { 2, 3 } },
      { win = 1000, pos = { 3, 0 }, end_pos = { 3, 3 } },
    }, matches)
  end)

  it("deals with smartcase", function()
    set([[
      foobar
      Line1
      line2
    ]])

    local matches = get_matches("Line")
    assert.same({
      { win = 1000, pos = { 2, 0 }, end_pos = { 2, 3 } },
    }, matches)
  end)

  it("finds matches on each line", function()
    set([[
      line1
      line2
      line3
    ]])

    local matches = get_matches("line")
    assert.same({
      { win = 1000, pos = { 1, 0 }, end_pos = { 1, 3 } },
      { win = 1000, pos = { 2, 0 }, end_pos = { 2, 3 } },
      { win = 1000, pos = { 3, 0 }, end_pos = { 3, 3 } },
    }, matches)
  end)

  it("handles '\\Vi\\zs\\.'", function()
    set([[
      line1
      line2
      line3
    ]])

    local matches = get_matches([[\Vi\zs\m.]])
    assert.same({
      { win = 1000, pos = { 1, 2 }, end_pos = { 1, 2 } },
      { win = 1000, pos = { 2, 2 }, end_pos = { 2, 2 } },
      { win = 1000, pos = { 3, 2 }, end_pos = { 3, 2 } },
    }, matches)
  end)

  it("handles ^", function()
    set([[
      foobar
      line1
      line2
    ]])

    local matches = get_matches("^")
    assert.same({
      { win = 1000, pos = { 1, 0 }, end_pos = { 1, 0 } },
      { win = 1000, pos = { 2, 0 }, end_pos = { 2, 0 } },
      { win = 1000, pos = { 3, 0 }, end_pos = { 3, 0 } },
    }, matches)
  end)

  it("handles ^", function()
    set([[
      foobar
      line1
      line2
    ]])

    local matches = get_matches("^")
    assert.same({
      { win = 1000, pos = { 1, 0 }, end_pos = { 1, 0 } },
      { win = 1000, pos = { 2, 0 }, end_pos = { 2, 0 } },
      { win = 1000, pos = { 3, 0 }, end_pos = { 3, 0 } },
    }, matches)
  end)

  it("handles ^.\\?", function()
    set([[
      foobar
      line1
      line2
    ]])

    local matches = get_matches("^.\\?")
    assert.same({
      { win = 1000, pos = { 1, 0 }, end_pos = { 1, 0 } },
      { win = 1000, pos = { 2, 0 }, end_pos = { 2, 0 } },
      { win = 1000, pos = { 3, 0 }, end_pos = { 3, 0 } },
    }, matches)
  end)

  it("handles ^l", function()
    set([[
      foobar
      line1
      line2
    ]])

    local matches = get_matches("^l")
    assert.same({
      { win = 1000, pos = { 2, 0 }, end_pos = { 2, 0 } },
      { win = 1000, pos = { 3, 0 }, end_pos = { 3, 0 } },
    }, matches)
  end)

  it("handles wrapping", function()
    set(
      [[
      foo
      line1
      foo
    ]],
      { 3, 0 }
    )

    local matches = get_matches("foo")
    assert.same({
      { win = 1000, pos = { 1, 0 }, end_pos = { 1, 2 } },
      { win = 1000, pos = { 3, 0 }, end_pos = { 3, 2 } },
    }, matches)
  end)
end)
