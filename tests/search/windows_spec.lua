local assert = require("luassert")
local child = require("mini.test").new_child_neovim()

-- Read the byte after the hit from the UI, then feed exactly the key we saw.
local function cell(win, row, byte)
  local pos = child.fn.screenpos(win, row or 2, byte or 7)
  assert.is_true(pos.row > 0)
  return child.fn.screenstring(pos.row, pos.col)
end

local function label(win, row, byte)
  local key = cell(win, row, byte)
  assert.matches("^%a$", key)
  return key
end

describe("labels in views of one buffer", function()
  local origin, other
  before_each(function()
    child.start()
    child.api.nvim_ui_attach(104, 22, { rgb = true })
    child.lua("vim.opt.rtp:prepend(...)", { vim.fn.getcwd() })
    origin, other = unpack(child.lua([[
      local flash = require("flash")
      flash.setup({ search = { window_labels = true }, modes = { char = { enabled = false } } })
      vim.keymap.set({ "n", "o", "x" }, "s", function() flash.jump() end)
      vim.keymap.set("o", "r", function() flash.remote() end)
      vim.keymap.set("o", "R", function() flash.treesitter_search() end)
      vim.keymap.set("c", "<C-s>", function() flash.toggle() end)
      api = vim.api
      api.nvim_buf_set_lines(0, 0, -1, false, { "top", "needle here now", "end" })
      other = api.nvim_get_current_win()
      vim.cmd.vsplit()
      origin = api.nvim_get_current_win()
      return {origin, other}
    ]]))
  end)
  after_each(child.stop)

  it("keeps the shared label and origin by default", function()
    child.lua([[require("flash").setup({ modes = { char = { enabled = false } } })]])
    child.type_keys("sneedle")
    assert.equal(label(origin), label(other))
    child.type_keys(label(other))
    assert.equal(origin, child.api.nvim_get_current_win())
    assert.same({ 2, 0 }, child.api.nvim_win_get_cursor(0))
  end)

  it("selects the other split and removes both labels", function()
    child.type_keys("sneedle")
    assert.is_not.equal(label(origin), label(other))
    child.type_keys(label(other))
    assert.equal(other, child.api.nvim_get_current_win())
    assert.same({ 2, 0 }, child.api.nvim_win_get_cursor(0))
    assert.same({ 1, 0 }, child.api.nvim_win_get_cursor(origin))
    assert.equal(" ", cell(origin))
    assert.equal(" ", cell(other))
  end)

  it("uses the destination cursor as the Visual anchor", function()
    child.api.nvim_win_set_cursor(other, { 2, 6 })
    child.type_keys("vsneedle")
    child.type_keys(label(other))
    assert.equal(other, child.api.nvim_get_current_win())
    assert.equal("v", child.fn.mode())
    child.type_keys("y")
    assert.equal("needle ", child.fn.getreg('"'))
  end)

  it("replays the count and register in the selected split and restores focus", function()
    child.type_keys('"a2drneedle')
    child.type_keys(label(other), "w")
    assert.is_true(vim.wait(1000, function()
      return child.api.nvim_get_current_win() == origin and child.fn.mode() == "n"
    end, 10))
    assert.equal("needle here ", child.fn.getreg("a"))
    assert.equal("now", child.fn.getline(2))
  end)

  it("toggles command-line labels and accepts the other split's key", function()
    child.api.nvim_buf_set_lines(0, 2, 3, false, { "needle again" })
    child.type_keys("/needle", "<C-s>")
    assert.is_not.equal(label(origin, 3), label(other, 3))
    child.type_keys("<C-s>")
    assert.equal(" ", cell(other, 3))
    child.type_keys("<C-s>")
    child.type_keys(label(other, 3))
    assert.is_true(vim.wait(1000, function()
      return child.fn.mode() == "n" and child.api.nvim_get_current_win() == other
    end, 10))
    assert.same({ 3, 0 }, child.api.nvim_win_get_cursor(0))
  end)

  it("keeps disjoint and overlapping views in the current tab", function()
    local third = child.lua([[
      local lines = {}
      for i = 1, 95 do lines[i] = (i == 15 or i == 35 or i == 75) and "needle " or "-" end
      api.nvim_buf_set_lines(0, 0, -1, false, lines)
      vim.cmd("tab split")
      vim.cmd.tabprevious()
      vim.cmd.vsplit()
      local third = api.nvim_get_current_win()
      for win, row in pairs({ [origin] = 1, [other] = 12, [third] = 70 }) do
        api.nvim_win_call(win, function() vim.cmd("normal! " .. row .. "Gzt") end)
      end
      return third
    ]])
    child.type_keys("sneedle")
    assert.is_not.equal(label(origin, 15), label(other, 15))
    assert.equal(3, child.lua([[return #require("flash.repeat")._states.jump.results]]))
    child.type_keys(label(third, 75))
    assert.same({ 75, 0 }, child.api.nvim_win_get_cursor(third))
  end)

  it("labels focusable floats and leaves an excluded view untouched", function()
    local float = child.lua([[
      local conf = { relative = "editor", width = 23, height = 3, row = 6, col = 3, style = "minimal" }
      local win = api.nvim_open_win(0, false, conf)
      conf.focusable, conf.row = false, 12
      api.nvim_open_win(0, false, conf)
      return win
    ]])
    child.type_keys("sneedle")
    assert.equal(" ", child.fn.screenstring(14, 10))
    local key = child.fn.screenstring(8, 10)
    assert.matches("^%a$", key)
    assert.is_not.equal(label(other), key)
    child.type_keys(key)
    assert.equal(float, child.api.nvim_get_current_win())
    assert.same({ 2, 0 }, child.api.nvim_win_get_cursor(0))
  end)

  it("draws a closed fold and an unfolded view independently", function()
    child.lua([[
      api.nvim_buf_set_lines(0, 2, -1, false, { "needle again", "end" })
      api.nvim_win_call(other, function() vim.cmd("2,3fold") end)
    ]])
    child.type_keys("sneedle")
    local key = label(other, 2, 1)
    assert.is_not.equal(label(origin, 2), key)
    assert.is_not.equal(label(origin, 3), key)
    child.type_keys(key)
    assert.equal(other, child.api.nvim_get_current_win())
    assert.equal(-1, child.fn.foldclosed(2))
  end)

  it("drops closed views and never draws old labels on a replacement buffer", function()
    child.type_keys("sneedle")
    assert.is_not.equal(label(origin), label(other))
    child.lua([[
      local buf = api.nvim_create_buf(false, true)
      api.nvim_buf_set_lines(buf, 0, -1, false, { "top", "xxxxxx " })
      api.nvim_win_set_buf(other, buf)
      vim.cmd.redraw()
    ]])
    assert.equal(" ", cell(other))
    child.lua("api.nvim_win_close(other, true); vim.cmd.redraw()")
    assert.equal(1, child.lua([[return #require("flash.repeat")._states.jump.wins]]))
    child.type_keys(label(origin))
    assert.same({ 2, 0 }, child.api.nvim_win_get_cursor(origin))
  end)

  it("uses a local label for a delete and repeats the confirmed motion", function()
    child.api.nvim_buf_set_lines(0, 0, -1, false, { "aaa needle bbb needle tail" })
    child.type_keys("dsneedle")
    child.type_keys(label(origin, 1, 11))
    assert.equal("eedle bbb needle tail", child.fn.getline(1))
    child.type_keys("w.")
    assert.equal("eedle eedle tail", child.fn.getline(1))
  end)

  local source = "local needle_value = 42"

  local function syntax_buffer()
    child.lua(
      [[
      vim.bo.filetype = "lua"
      api.nvim_buf_set_lines(0, 0, -1, false, { ... })
      api.nvim_win_set_cursor(origin, {1, 7})
      vim.keymap.set({"o","x"}, "R", function() require("flash").treesitter_search() end)
      vim.keymap.set("n", "S", function() require("flash").treesitter() end)
      function row(win)
        local p = vim.fn.win_screenpos(win)
        local cells = {}
        for col = p[2], p[2] + api.nvim_win_get_width(win) - 1 do
          cells[#cells+1] = vim.fn.screenstring(p[1], col)
        end
        return vim.trim(table.concat(cells))
      end
    ]],
      { source }
    )
  end

  -- The variable and its enclosing declaration share a start. Both labels
  -- must stay inline, and the identifier's key must appear at both ends.
  local function syntax_key(win)
    local row = child.lua("return row(...)", { win })
    local before, key = row:match("^%a%alocal (%a%a)needle_value(%a) = 42%a%a%a$")
    assert.is_string(key, row)
    assert.matches(key, before)
    return key
  end

  it("yanks the inline node in the requested window and restores the origin", function()
    syntax_buffer()
    child.lua([[api.nvim_create_autocmd("TextYankPost", {
      callback = function() yanked_in = api.nvim_get_current_win() end,
    })]])
    child.type_keys('"byRneedle')
    local key = syntax_key(other)
    assert.is_not.equal(syntax_key(origin), key)
    child.type_keys(key)
    assert.is_true(vim.wait(1000, function()
      return child.fn.getreg("b") == "needle_value" and child.api.nvim_get_current_win() == origin
    end, 10))
    assert.equal(other, child.lua("return yanked_in"))
    assert.same({ source, source }, child.lua("return {row(origin),row(other)}"))
  end)

  it("selects the displayed inline range in the other split in Visual mode", function()
    syntax_buffer()
    child.type_keys("vRneedle")
    child.type_keys(syntax_key(other))
    assert.equal(other, child.api.nvim_get_current_win())
    child.type_keys("y")
    assert.equal("needle_value", child.fn.getreg('"'))
  end)

  it("keeps cursor-based Treesitter selection in the active split", function()
    syntax_buffer()
    child.type_keys("S")
    syntax_key(origin)
    assert.equal(source, child.lua("return row(other)"))
    child.type_keys(";", ",", "<CR>", "y")
    assert.equal("needle_value", child.fn.getreg('"'))
  end)

  for _, failure in ipairs({ "disabled", "absent", "error", "wrong window" }) do
    it("shares one selectable inline range when window scoping is " .. failure, function()
      syntax_buffer()
      child.lua(
        [[
        local failure = ...
        if failure == "disabled" then
          require("flash").setup({ modes = { char = { enabled = false } } })
        elseif failure == "absent" then
          api.nvim__ns_set = nil
        else
          local get = api.nvim__ns_get
          api.nvim__ns_get = function(ns)
            local scope = get(ns)
            if scope.wins[1] == other then
              if failure == "error" then error("unsupported") end
              return { wins = {origin} }
            end
            return scope
          end
        end
      ]],
        { failure }
      )
      child.type_keys("yRneedle")
      local key = syntax_key(other)
      assert.equal(syntax_key(origin), key)
      child.type_keys(key)
      assert.equal("needle_value", child.fn.getreg('"'))
      assert.same({ source, source }, child.lua("return {row(origin),row(other)}"))
    end)
  end

  it("keeps wrapped wide text and screen columns aligned with native inline marks", function()
    local layouts = child.lua([[
      vim.cmd("vertical resize 27")
      api.nvim_buf_set_lines(0, 0, -1, false, {string.rep("猫", 11) .. "needle here", "tail"})
      local function layout(win)
        local xy = vim.fn.win_screenpos(win)
        local cells = {}
        for r = xy[1], xy[1]+2 do
          for c = xy[2], xy[2]+api.nvim_win_get_width(win)-1 do
            cells[#cells+1] = vim.fn.screenstring(r, c)
          end
        end
        return {table.concat(cells), vim.fn.screenpos(win, 1, 41), vim.fn.screenpos(win, 2, 1)}
      end
      local function draw(enabled)
        local state = require("flash.state").new({
          pattern = "needle",
          search = {window_labels = enabled},
          label = {style = "inline", before = true, after = true, format = function(opts)
            return {{"[", "Comment"}, {opts.match.label, opts.hl_group}, {"]", "Comment"}}
          end}
        })
        vim.cmd("redraw!")
        local result = {layout(origin),layout(other)}
        state:hide()
        return result
      end
      return {draw(false), draw(true)}
    ]])
    local keys = {}
    for i = 1, 2 do
      for _, views in ipairs(layouts) do
        local text = views[i][1]
        local key = text:match("%[(%a)%]needle%[%1%]")
        assert.is_string(key, text)
        if views == layouts[2] then
          keys[i] = key
        end
        views[i][1] = text:gsub("%[%a%]", "[_]")
      end
    end
    assert.is_not.equal(keys[1], keys[2])
    assert.same(layouts[1], layouts[2])
  end)

  it("removes old inline marks on buffer replacement, split closure and interruption", function()
    syntax_buffer()
    child.type_keys("yRneedle")
    assert.is_not.equal(syntax_key(origin), syntax_key(other))
    child.lua([[
      saved = api.nvim_get_current_buf()
      replacement = api.nvim_create_buf(false, true)
      api.nvim_buf_set_lines(replacement, 0, -1, false, {"unrelated text"})
      api.nvim_win_set_buf(other, replacement)
      vim.cmd.redraw()
    ]])
    assert.equal("unrelated text", child.lua("return row(other)"))
    child.lua("api.nvim_win_close(other, true); vim.cmd.redraw()")
    syntax_key(origin)
    child.type_keys("<C-c>")
    assert.equal(source, child.lua("return row(origin)"))
    for _, buf in ipairs({ "saved", "replacement" }) do
      assert.same({}, child.lua("return api.nvim_buf_get_extmarks(" .. buf .. ", -1, 0, -1, {type='virt_text'})"))
    end
  end)

  it("reuses inline namespaces across splits and keeps simultaneous sessions independent", function()
    local report = child.lua([[
      local State = require("flash.state")
      local allocated, create = 0, api.nvim_create_namespace
      api.nvim_create_namespace = function(name)
        if name == "" then allocated = allocated + 1 end
        return create(name)
      end
      local function start()
        return State.new({ pattern = "needle", label = {style = "inline"} })
      end
      local first, second = start(), start()
      local function marks()
        return #api.nvim_buf_get_extmarks(0, -1, 0, -1, {type = "virt_text"})
      end
      local both = marks()
      first:hide()
      local one = marks()
      for _ = 1, 12 do
        vim.cmd.split()
        second:update()
        vim.cmd.close()
        second:update()
      end
      second:hide()
      local ok = pcall(State.new, {pattern="needle", label={style="inline",format=function()
        error("formatter failed")
      end}})
      local last = start()
      last:hide()
      return {both, one, marks(), allocated, ok}
    ]])
    assert.same({ 4, 2, 0, 4, false }, report)
  end)

  it("leaves a replacement destination cursor alone during WinEnter", function()
    child.type_keys("sneedle")
    local key = label(other)
    child.lua([[
      api.nvim_create_autocmd("WinEnter", { once = true, callback = function()
        local buf = api.nvim_create_buf(false, true)
        api.nvim_buf_set_lines(buf, 0, -1, false, { "safe", "replacement" })
        api.nvim_win_set_buf(other, buf)
      end })
    ]])
    child.type_keys(key)
    assert.same({ 1, 0 }, child.api.nvim_win_get_cursor(other))
    assert.equal("safe", child.fn.getline(1))
  end)

  it("yanks the selected syntax node from the other split", function()
    child.lua([[
      vim.bo.filetype = "lua"
      api.nvim_buf_set_lines(0, 0, -1, false, { "local needle_value = 42" })
    ]])
    child.lua([[
      vim.keymap.set("o", "R", function()
        require("flash").treesitter_search({ label = { before = false, style = "overlay" } })
      end)
    ]])
    child.type_keys('"byRneedle')
    local key = child.lua([[
      for _, m in ipairs(require("flash.repeat")._states["treesitter-search"].results) do
        if m.win == other and m.label and m.node:type() == "identifier" then return m.label end
      end
    ]])
    assert.is_string(key)
    local row = child.lua([[
      local cells = {}
      for col = vim.fn.win_screenpos(other)[2], vim.o.columns do
        cells[#cells+1] = vim.fn.screenstring(1, col)
      end
      return table.concat(cells)
    ]])
    assert.matches("needle_value" .. key, row)
    child.type_keys(key)
    assert.is_true(vim.wait(1000, function()
      return child.fn.getreg("b") == "needle_value"
    end, 10))
    assert.equal(origin, child.api.nvim_get_current_win())
  end)

  it("checks literal continuations once per buffer and releases each view on hide", function()
    local report = child.lua([[
      local Labeler = require("flash.labeler")
      local State = require("flash.state")
      local skip, scans = Labeler.skip, 0
      function Labeler:skip(...)
        scans = scans + 1
        return skip(self, ...)
      end
      local state = State.new({ pattern = "needle" })
      local count = vim.tbl_count(api.nvim_get_namespaces())
      local initial = scans
      vim.cmd("redraw!")
      vim.cmd("redraw!")
      local idle = scans
      for _ = 1, 10 do
        vim.cmd.split()
        state:update()
        vim.cmd.close()
        state:update()
      end
      state:hide()
      return {initial, idle, vim.tbl_count(api.nvim_get_namespaces()) - count, state.decorations == nil}
    ]])
    assert.same({ 1, 1, 0, true }, report)
  end)

  it("keeps wrapped Unicode targets distinct in three unequal splits", function()
    local third = child.lua([[
      vim.cmd.vsplit()
      vim.cmd("vertical resize 22")
      api.nvim_buf_set_lines(0, 1, 2, false, { string.rep("猫", 16) .. "needle " })
      return api.nvim_get_current_win()
    ]])
    child.type_keys("sneedle")
    local keys = {}
    for _, win in ipairs({ origin, other, third }) do
      keys[label(win, 2, 55)] = true
    end
    assert.equal(3, vim.tbl_count(keys))
    child.type_keys(label(other, 2, 55))
    assert.equal(other, child.api.nvim_get_current_win())
    assert.same({ 2, 48 }, child.api.nvim_win_get_cursor(0))
  end)

  for _, key in ipairs({ "<Esc>", "<C-c>" }) do
    it("removes ephemeral labels on " .. key, function()
      child.type_keys("sneedle")
      assert.is_not.equal(label(origin), label(other))
      child.type_keys(key)
      assert.equal(" ", cell(other))
      assert.equal(" ", cell(origin))
      assert.same({}, child.lua([[return api.nvim_buf_get_extmarks(0, api.nvim_get_namespaces().flash, 0, -1, {})]]))
    end)
  end
end)
