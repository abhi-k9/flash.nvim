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

  it("keeps distinct labels on a call and its name across redraws", function()
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "local result = needle()" })
    vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "n", false)
    local state = require("flash").treesitter_search({ pattern = "nee" })
    state:show()
    local function labels()
      local ret = {}
      for _, m in ipairs(state.results) do
        if m.node and m.pos.col == 15 then
          ret[m.node:type()] = m.label
        end
      end
      return ret
    end
    local before = labels()
    state:update({ force = true })
    local after = labels()
    state:hide()
    assert.is_string(before.identifier)
    assert.is_string(before.function_call)
    assert.is_not.same(before.identifier, before.function_call)
    assert.same(before, after)
  end)

  it("refreshes injected nodes when the language of a fenced block changes", function()
    vim.bo[buf].filetype = "markdown"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "```lua",
      "local function needle_one() end",
      "```",
      "```lua",
      "local function needle_two() end",
      "```",
    })
    vim.api.nvim_feedkeys(require("flash.util").ESC, "n", false)
    local state = require("flash").treesitter_search({ pattern = "needle", search = { multi_window = false } })
    local function declarations()
      local rows = {}
      for _, match in ipairs(state.results) do
        if match.node and match.node:type() == "function_declaration" then
          rows[#rows + 1] = match.pos[1]
        end
      end
      return rows
    end
    assert.same({ 2, 5 }, declarations())
    vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "```text" })
    state:show()
    assert.same({ 5 }, declarations())
    state:hide()
  end)

  it("keeps nested labels and depths when several hits share parents", function()
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "local needle = needle(needle(needle))" })
    local function ranges(filter)
      vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "n", false)
      local state = require("flash").treesitter_search({ pattern = "nee", filter = filter })
      local result = {}
      for _, m in ipairs(state.results) do
        result[#result + 1] = { m.pos, m.end_pos, m.depth, m.label }
      end
      return result
    end
    local parents = 0
    local full = ranges(function(matches)
      for _, m in ipairs(matches) do
        if m.node and m.node:type() == "variable_declaration" then
          parents = parents + 1
        end
      end
    end)
    assert.same(4, parents)
    assert.same(full, ranges())
  end)

  it("uses the cursor of the requested split when no position is given", function()
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "local a = 1", "local b = 2" })
    local win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_cursor(win, { 2, 6 })
    vim.cmd("split")
    vim.api.nvim_win_set_cursor(0, { 1, 6 })
    local node = Treesitter.get_nodes(win)[1]
    vim.cmd("close")
    assert.same({ 2, 6 }, node.pos)
  end)

  it("anchors a node ending in UTF-8 at the character's first byte", function()
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'return "猫"' })
    local node = Treesitter.get_nodes(vim.api.nvim_get_current_win(), { 1, 8 })[1]
    assert.same({ 1, 8 }, node.pos)
    assert.same({ 1, 8 }, node.end_pos)
  end)
end)

describe("Treesitter selection modes", function()
  local child = require("mini.test").new_child_neovim()
  local func = { "  local function demo(value)", "    return value", "  end" }

  before_each(function()
    child.start()
    child.api.nvim_ui_attach(60, 16, { rgb = true })
    child.lua("vim.opt.rtp:prepend(...)", { vim.fn.getcwd() })
    child.lua([[
      local flash = require("flash")
      flash.setup({ treesitter = { linewise = { function_declaration = true } } })
      vim.keymap.set({ "n", "x", "o" }, "S", function() flash.treesitter() end)
      vim.keymap.set({ "n", "x", "o" }, "R", function() flash.treesitter_search() end)
      vim.bo.filetype = "lua"
    ]])
    child.api.nvim_buf_set_lines(0, 0, -1, false, { "if enabled then", unpack(func) })
    child.api.nvim_buf_set_lines(0, -1, -1, false, { "end", "-- paste here" })
    child.api.nvim_win_set_cursor(0, { 2, 17 })
  end)

  after_each(child.stop)

  it("yanks and pastes a function with its first line indented", function()
    child.type_keys("yS;<CR>")
    assert.same("V", child.fn.getregtype('"'))
    assert.same(func, child.fn.getreg('"', 1, true))
    child.type_keys("Gp")
    assert.same(func, child.api.nvim_buf_get_lines(0, 6, -1, false))
  end)

  it("shrinks from a linewise function to a characterwise identifier", function()
    child.type_keys("S;,<CR>y")
    assert.same("v", child.fn.getregtype('"'))
    assert.same("demo", child.fn.getreg('"'))
  end)

  it("keeps functions characterwise with the default options", function()
    child.lua('require("flash").setup({})')
    child.type_keys("yS;<CR>")
    assert.same("v", child.fn.getregtype('"'))
    assert.same(vim.trim(func[1]), child.fn.getreg('"', 1, true)[1])
  end)

  it("yanks a linewise Treesitter search result from another window", function()
    local target = child.api.nvim_get_current_win()
    child.cmd("new")
    local origin = child.api.nvim_get_current_win()
    -- The origin has matching text but no parser. Only the Lua split is eligible.
    child.api.nvim_buf_set_lines(0, 0, -1, false, { "demo" })
    child.type_keys("yRdem")
    local wins = child.lua([[return require("flash.repeat")._states["treesitter-search"].wins]])
    assert.same({ target }, wins)
    local label = child.lua([[
      for _, match in ipairs(require("flash.repeat")._states["treesitter-search"].results) do
        if match.node and match.node:type() == "function_declaration" then
          return match.label
        end
      end
    ]])
    assert.is_string(label)
    child.type_keys(label)
    assert.same("V", child.fn.getregtype('"'))
    assert.same(func, child.fn.getreg('"', 1, true))
    assert.same(origin, child.api.nvim_get_current_win())
  end)
end)
