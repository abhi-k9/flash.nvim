local State = require("flash.state")
local assert = require("luassert")

describe("unicode", function()
  local labels = "😅😀🏇🐎🐴🐵🐒"

  it("splits labels", function()
    local state = State.new({ labels = labels })
    assert.same({ "😅", "😀", "🏇", "🐎", "🐴", "🐵", "🐒" }, state:labels())
    state:hide()
  end)

  it("highlights the entire last character, including combining marks", function()
    local accent = "e" .. vim.fn.nr2char(0x301)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "猫 " .. accent .. " z" })
    local state = State.new({
      pattern = "猫\\|" .. accent,
      search = { mode = "search" },
      highlight = { backdrop = false },
    })
    local ends = {}
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, state.ns, 0, -1, { details = true })) do
      if mark[4].end_col then
        ends[mark[3]] = mark[4].end_col
      end
    end
    state:hide()
    assert.same({ [0] = 3, [4] = 7 }, ends)
  end)

  it("erases one character and recognizes a multibyte trigger", function()
    local pattern = require("flash.search.pattern").new("猫é⚡", "exact", "⚡")
    local bs = require("flash.util").BS
    assert.same(3, pattern.length)
    assert.same([[\V猫é]], pattern.search)
    assert.same("猫é", pattern:extend(bs))
    pattern:set("猫")
    assert.same("", pattern:extend(bs))
    pattern:set("")
    assert.same("", pattern:extend(bs))
  end)

  it("waits for the minimum number of characters before showing labels", function()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "猫é 猫é" })
    local state = State.new({ pattern = "猫", label = { min_pattern_length = 2 } })
    assert.same(2, #state.results)
    assert.is_nil(state.results[1].label)
    state:update({ pattern = "猫é" })
    assert.is_string(state.results[1].label)
    state:hide()
  end)
end)
