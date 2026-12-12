local Labeler = require("flash.labeler")
local State = require("flash.state")
local assert = require("luassert")

describe("labeler", function()
  local function set(text, pos)
    local lines = vim.split(vim.trim(text), "\n")
    lines = vim.tbl_map(function(line)
      return vim.trim(line)
    end, lines)
    vim.api.nvim_buf_set_lines(1, 0, -1, false, lines)
    vim.api.nvim_win_set_cursor(0, pos or { 1, 0 })
  end

  local function search(pattern)
    local state = State.new({ pattern = pattern, search = {
      mode = "search",
    } })
    return Labeler.new(state)
  end

  before_each(function()
    vim.opt.ignorecase = true
    vim.opt.smartcase = true
  end)

  it("skips labels", function()
    set([[
      foo foo
      bar
      barfoo
    ]])
    local labels = search("bar"):skip(1000, { "a", "b", "c", "f" })
    assert.same({ "a", "b", "c" }, labels)
  end)

  it("treats punctuation as literal keys when checking possible continuations", function()
    set([[ca] ca- ca^ ca\ ca[ cat]])
    local labels = { "^", "a", "-", "z", "]", "[", "\\", "t" }
    assert.same({ "a", "z" }, search("ca"):skip(0, labels))
    set([[ca\ cat]])
    assert.same({ "[", "z" }, search("ca"):skip(0, { "[", "t", "z" }))
  end)

  it("handles literal backslashes in collections with cpo-l", function()
    set([[ca] ca\ cat]])
    local cpo = vim.o.cpoptions
    vim.opt.cpoptions:append("l")
    local labels = search("ca"):skip(0, { "]", "\\", "t", "z" })
    vim.o.cpoptions = cpo
    assert.same({ "z" }, labels)
  end)

  it("keeps labels available after a very magic pattern", function()
    set("cat bat")
    assert.same({ "z" }, search([[\v(c|b)a]]):skip(0, { "t", "z" }))
  end)

  it("honors smartcase in the search text even with uppercase and multibyte labels", function()
    set("Cat CaÉ")
    assert.same({ "z" }, search("ca"):skip(0, { "T", "é", "É", "z" }))
    set("CaT")
    assert.same({ "z" }, search("Ca"):skip(0, { "T", "z" }))
  end)

  it("keeps custom inline offsets stable across redraws", function()
    set("one two three")
    local before = { 0, -1 }
    local state =
      State.new({ ns = "flash_inline", pattern = "two", label = { style = "inline", before = before, after = false } })
    state:update({ force = true })
    local marks = vim.api.nvim_buf_get_extmarks(0, state.ns, 0, -1, { type = "virt_text" })
    state:hide()
    assert.same({ 0, -1 }, before)
    assert.same({ 0, -1 }, state.opts.label.before)
    assert.same(4, marks[1][3])
  end)

  it("labels a fold in each split when the folds start on the same line", function()
    local original = vim.api.nvim_get_current_win()
    local function split_with_fold()
      vim.cmd("new")
      vim.bo.bufhidden = "wipe"
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "top", "xy xy", "xy", "end" })
      vim.cmd("setlocal foldmethod=manual foldenable")
      vim.cmd("2,3fold")
      return vim.api.nvim_get_current_win()
    end
    local first = split_with_fold()
    local second = split_with_fold()
    local state = State.new({ pattern = "xy", label = { current = true } })
    local counts = {}
    for _, match in ipairs(state.results) do
      if match.fold == 2 and match.label then
        counts[match.win] = (counts[match.win] or 0) + 1
      end
    end
    state:hide()
    vim.api.nvim_win_close(second, true)
    vim.api.nvim_win_close(first, true)
    vim.api.nvim_set_current_win(original)
    assert.same({ [first] = 1, [second] = 1 }, counts)
  end)
  it("skips all labels for an empty pattern", function()
    set([[
       test pattern
     ]])
    local labels = search(""):skip(1000, { "a", "b", "c", "t" })
    assert.same({}, labels)
  end)

  it("skips all labels for an invalid pattern", function()
    set([[
       invalid pattern
     ]])
    local labels = search("[i"):skip(1000, { "a", "b", "i", "v" })
    assert.same({}, labels)
  end)

  it("skips all labels when pattern ends with unescaped backslash", function()
    set([[
       pattern with backslash\
     ]])
    local labels = search("backslash\\"):skip(1000, { "a", "b", "s", "\\" })
    assert.same({}, labels)
    assert.same({}, search([[foo\\\]]):skip(0, { "a" }))
    assert.same({ "a" }, search([[foo\\]]):skip(0, { "a" }))
  end)

  it("skips label that matches pattern", function()
    set([[
       pattern withc
     ]])
    local labels = search("with"):skip(1000, { "a", "b", "c", "p", "w" })
    assert.same({ "a", "b", "p", "w" }, labels)
  end)

  it("considers ignorecase when skipping labels", function()
    set([[
       pattern withC
     ]])
    vim.opt.ignorecase = true
    local labels = search("with"):skip(1000, { "a", "b", "C", "p", "w" })
    assert.same({ "a", "b", "p", "w" }, labels)
  end)

  it("skips lowercase labels after a matching uppercase continuation", function()
    set([[
       pattern withC
     ]])
    vim.opt.ignorecase = true
    local labels = search("with"):skip(1000, { "a", "b", "c", "p", "w" })
    assert.same({ "a", "b", "p", "w" }, labels)
  end)

  it("skips uppercase labels after a matching lowercase continuation", function()
    set([[
       pattern withc
     ]])
    vim.opt.ignorecase = true
    local labels = search("with"):skip(1000, { "a", "b", "C", "p", "w" })
    assert.same({ "a", "b", "p", "w" }, labels)
  end)

  it("skips all labels when pattern is an incomplete regex", function()
    set([[
       pattern with incomplete regex (
     ]])
    local labels = search("regex \\("):skip(1000, { "a", "b", "i", "r", "(" })
    assert.same({}, labels)
  end)
end)
