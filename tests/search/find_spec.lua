local Search = require("flash.search")
local State = require("flash.state")
local assert = require("luassert")
local set = dofile("tests/buffer.lua")

describe("search", function()
  before_each(function()
    vim.opt.ignorecase = true
    vim.opt.smartcase = true
    vim.api.nvim_buf_set_lines(1, 0, -1, false, {})
  end)

  ---@param opts? Flash.State.Config | string
  local function get_search(opts)
    if type(opts) == "string" then
      opts = { pattern = opts }
    end
    local state = State.new(opts)
    local win = vim.api.nvim_get_current_win()
    return Search.new(win, state)
  end

  it("finds matches", function()
    set([[
      foobar
      line1
      line2
    ]])

    local search = get_search("line")
    local matches = search:get()
    assert.same("\\Vline", search.state.pattern.search)
    assert.same({
      { win = 1000, pos = { 2, 0 }, end_pos = { 2, 3 } },
      { win = 1000, pos = { 3, 0 }, end_pos = { 3, 3 } },
    }, matches)
    assert.same({ win = 1000, pos = { 2, 0 }, end_pos = { 2, 3 } }, search:find())
    assert.same({ win = 1000, pos = { 3, 0 }, end_pos = { 3, 3 } }, search:find({ count = 2 }))
    assert.same({ win = 1000, pos = { 3, 0 }, end_pos = { 3, 3 } }, search:find({ forward = false }))
  end)

  it("searches back from past an empty last line without changing the saved position", function()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "needle", "" })
    local pos = require("flash.search.pos")({ 3, 0 })
    local match = get_search("needle"):find({ pos = pos, forward = false, wrap = false })
    assert.same({ 1, 0 }, match.pos)
    assert.same({ 3, 0 }, pos)
  end)

  it("stops a counted search on the first miss", function()
    local search = get_search("missing")
    local calls = 0
    search._next = function()
      calls = calls + 1
    end
    assert.is_nil(search:find({ count = 1000, wrap = false }))
    assert.same(1, calls)
  end)
end)
