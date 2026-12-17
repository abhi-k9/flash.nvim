local assert = require("luassert")
local child = require("mini.test").new_child_neovim()

-- Use the same two windows for a native command and its Flash equivalent.
-- Each run gets fresh registers, including two independent clipboards.
local function start(clipboard, showcmd)
  child.start()
  child.api.nvim_ui_attach(80, 24, { rgb = true })
  child.lua("vim.opt.rtp:prepend(...)", { vim.fn.getcwd() })
  child.lua(
    [[
    local provider = { name = "test", copy = {}, paste = {} }
    local clips = {}
    for _, name in ipairs({ "+", "*" }) do
      provider.copy[name] = function(lines, kind) clips[name] = { lines, kind } end
      provider.paste[name] = function() return clips[name] or { { "" }, "v" } end
    end
    vim.g.clipboard = provider
    local clipboard, showcmd = ...
    vim.o.clipboard = clipboard
    vim.o.showcmd = showcmd
    for _, name in ipairs({ "0", "1", "2", "-", "a" }) do
      vim.fn.setreg(name, "sentinel")
    end
    local events = {}
    vim.api.nvim_create_autocmd("TextYankPost", {
      callback = function()
        table.insert(events, { vim.v.event.operator, vim.v.event.regname, vim.v.event.regtype })
      end,
    })
    require("flash").setup({ modes = { char = { enabled = false } } })
    vim.keymap.set("o", "r", function() require("flash").remote() end)
    vim.keymap.set("o", "R", function() require("flash").treesitter_search() end)
    vim.keymap.set("n", "Y", "y")
    vim.keymap.set("o", "Q", "iw")
    target = vim.api.nvim_get_current_win()
    local buf = vim.api.nvim_get_current_buf()
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "foo bar", "two words", "last" })
    vim.cmd("new")
    function snapshot()
      local result = { lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false), clips = clips, events = events }
      for _, name in ipairs({ '"', "0", "1", "2", "-", "a" }) do
        result[name] = { vim.fn.getreg(name), vim.fn.getregtype(name) }
      end
      return result
    end
  ]],
    { clipboard, showcmd ~= false }
  )
  -- Finish a Normal command after changing 'clipboard' so v:register
  -- reflects the new default even on the first operator.
  child.type_keys("0")
  return child.api.nvim_get_current_win()
end

local function remote(operator)
  child.type_keys(operator .. "rfo")
  local label = child.lua('return require("flash.repeat")._states.jump.results[1].label')
  assert.is_string(label)
  child.type_keys(label)
  assert.same("no", child.fn.mode(1))
  assert.same(child.lua("return target"), child.api.nvim_get_current_win())
end

local function restored(origin)
  assert.is_true(vim.wait(1000, function()
    return child.fn.mode(1) == "n" and child.api.nvim_get_current_win() == origin
  end, 10))
end

local function compare(clipboard, operator, motion, opts)
  opts = opts or {}
  start(clipboard, opts.showcmd)
  child.type_keys("<C-w>w", operator .. motion)
  if opts.repeat_edit then
    child.type_keys("j0.")
  end
  local expected = child.lua("return snapshot()")
  child.stop()

  local origin = start(clipboard, opts.showcmd)
  remote(operator)
  child.type_keys(motion)
  restored(origin)
  if opts.repeat_edit then
    child.type_keys("<C-w>w", "j0.")
  end
  assert.same(expected, child.lua("return snapshot()"))
end

describe("remote registers", function()
  after_each(child.stop)

  for _, clipboard in ipairs({ "", "unnamed", "unnamedplus", "unnamed,unnamedplus" }) do
    for _, prefix in ipairs({ "", '"+', '"*', '""' }) do
      for _, op in ipairs({ "y", "d", "c" }) do
        local motion = op == "c" and "iwnew<Esc>" or "iw"
        it(("matches %s%s%s with clipboard=%s"):format(prefix, op, motion, clipboard), function()
          compare(clipboard, prefix .. op, motion)
        end)
      end
    end
  end

  for _, op in ipairs({ '"ay', '"Ay', '"_y', '"0y', '"2y', '"_d', '"1d', '"Ad', "2y", "y2", '"+2y', '"a2d' }) do
    it("matches " .. op .. "iw", function()
      compare("unnamedplus", op, "iw")
    end)
  end

  it("shifts numbered registers for a linewise delete", function()
    compare("unnamed,unnamedplus", "d", "d")
  end)

  it("honors a mapped operator and mapped text object", function()
    compare("unnamed", '"*Y', "Q")
  end)

  for _, op in ipairs({ "y", '"*y', '"_d' }) do
    it("matches " .. op .. " with a hidden command and both clipboard flags", function()
      compare("unnamedplus,unnamed", op, "iw", { showcmd = false })
    end)
  end

  for _, prefix in ipairs({ "", '"+', '"a' }) do
    it("preserves " .. prefix .. "y on a remote Treesitter range", function()
      local origin = start("unnamedplus")
      child.lua([[
        local buf = vim.api.nvim_win_get_buf(target)
        vim.bo[buf].filetype = "lua"
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "local foo = 1" })
        -- A scrollbar refresh can toggle Visual/Select twice before
        -- Neovim processes the queued register and operator.
        vim.api.nvim_create_autocmd("ModeChanged", {
          pattern = "*:v",
          once = true,
          callback = vim.schedule_wrap(function()
            vim.cmd("noautocmd normal! " .. vim.keycode("<C-g><C-g>"))
          end),
        })
      ]])
      child.type_keys(prefix .. "yRfo")
      local label = child.lua([[
        for _, m in ipairs(require("flash.repeat")._states["treesitter-search"].results) do
          if m.node and m.node:type() == "identifier" then return m.label end
        end
      ]])
      assert.is_string(label)
      child.type_keys(label)
      restored(origin)
      local result = child.lua("return snapshot()")
      assert.same({ { "y", prefix:sub(2), "v" } }, result.events)
      assert.same(prefix == "" and "foo" or "sentinel", result["0"][1])
      assert.same(prefix == '"a' and "foo" or "sentinel", result.a[1])
      if prefix ~= '"a' then
        assert.same({ { "foo" }, "v" }, result.clips["+"])
      end
    end)
  end

  for _, op in ipairs({ "d", '"+d', '"ac' }) do
    it("repeats " .. op .. " at the next cursor", function()
      compare("unnamedplus", op, op == '"ac' and "iwnew<Esc>" or "iw", { repeat_edit = true })
    end)
  end

  for _, cancel in ipairs({ "<Esc>", "<C-c>" }) do
    it("cancels with " .. cancel .. " before and after choosing a label", function()
      local origin = start("unnamedplus")
      local before = child.lua("return snapshot()")
      child.type_keys('"+drfo', cancel)
      restored(origin)
      remote('"+d')
      child.type_keys(cancel)
      restored(origin)
      assert.same(before, child.lua("return snapshot()"))
      remote("y")
      child.type_keys("iw")
      assert.same("foo", child.fn.getreg("0"))
    end)
  end
end)

describe("remote ownership", function()
  local origin
  before_each(function()
    origin = start("")
    child.lua([[
      api = vim.api
      origin = api.nvim_get_current_win()
      dest = api.nvim_win_get_buf(target)
      draft = api.nvim_create_buf(true, false)
      api.nvim_buf_set_lines(draft, 0, -1, false, { "precious other draft", "two", "three", "four" })
      api.nvim_buf_set_lines(0, 0, -1, false, { "origin" })
      vim.o.selection = "exclusive"
      require("flash.repeat").setup()
      function replace(win)
        api.nvim_win_set_buf(win, draft)
        api.nvim_win_set_cursor(win, { 4, 0 })
      end
      function watch()
        return { vim.on_key(), #api.nvim_get_autocmds({ event = { "ModeChanged", "InsertLeave", "WinEnter", "BufEnter", "SafeState", "TextChanged" } }) }
      end
      initial = watch()
    ]])
  end)
  after_each(child.stop)

  local function label(operator)
    child.type_keys(operator .. "rfo")
    return child.lua('return require("flash.repeat")._states.jump.results[1].label')
  end

  local function clean()
    assert.same("exclusive", child.o.selection)
    assert.same(child.lua("return initial"), child.lua("return watch()"))
    assert.same("", child.v.errmsg)
  end

  local function unchanged()
    assert.same("precious other draft", child.lua("return api.nvim_buf_get_lines(draft, 0, 1, false)[1]"))
    assert.same("foo bar", child.lua("return snapshot().lines[1]"))
    assert.same("origin", child.lua("return api.nvim_buf_get_lines(api.nvim_win_get_buf(origin),0,1,false)[1]"))
    assert.same({}, child.lua("return snapshot().events"))
  end

  for _, when in ipairs({ "WinEnter", "scheduled", "pending" }) do
    it("cancels a delete on destination replacement at " .. when, function()
      if when == "pending" then
        remote("d")
        child.lua("api.nvim_win_set_buf(target, draft)")
      else
        child.lua(
          [[
          local scheduled = ...
          local function swap() api.nvim_win_set_buf(target, draft) end
          api.nvim_create_autocmd("WinEnter", {
            once = true,
            callback = scheduled and vim.schedule_wrap(swap) or swap,
          })
        ]],
          { when == "scheduled" }
        )
        child.type_keys(label("d"))
      end
      -- Only supply a motion to an operator that is still pending.
      if child.fn.mode(1) == "no" then
        child.type_keys("iw")
      end
      unchanged()
      restored(origin)
      clean()
    end)
  end

  it("does not restore focus or a saved view into a replacement origin", function()
    remote("c")
    child.type_keys("iwnew")
    assert.same("i", child.fn.mode())
    child.lua("replace(origin)")
    child.type_keys("<Esc>")
    assert.same({ 4, 0 }, child.api.nvim_win_get_cursor(origin))
    assert.same(child.lua("return target"), child.api.nvim_get_current_win())
    assert.same("new bar", child.lua("return snapshot().lines[1]"))
    clean()
  end)

  it("keeps a queued register, count and motion on the destination", function()
    child.type_keys(label('"a2d') .. "iw")
    assert.same("bar", child.lua("return snapshot().lines[1]"))
    assert.same("foo ", child.fn.getreg("a"))
    assert.same("origin", child.api.nvim_get_current_line())
    restored(origin)
    clean()
  end)

  for _, op in ipairs({ '"ac', '"a2d', '"ay' }) do
    it("drops a stale replay with queued input for " .. op, function()
      child.lua([[
        api.nvim_create_autocmd("WinEnter", {
          once = true,
          callback = vim.schedule_wrap(function() api.nvim_win_set_buf(target, draft) end),
        })
      ]])
      child.type_keys(label(op) .. "iw")
      unchanged()
      restored(origin)
      assert.same("sentinel", child.fn.getreg("a"))
      clean()
      child.type_keys("yiw")
      assert.same("origin", child.fn.getreg("0"))
    end)
  end

  it("rejects an edit while the motion is pending", function()
    remote("d")
    child.lua([[api.nvim_buf_set_lines(dest, 0, 1, false, { "fresh words" })]])
    if child.fn.mode(1) == "no" then
      child.type_keys("iw")
    end
    restored(origin)
    assert.same("fresh words", child.lua("return snapshot().lines[1]"))
    clean()
  end)

  it("accepts a renamed destination and restores each split's own view", function()
    child.lua([[
      api.nvim_win_set_cursor(target,{2,2})
      local lines = {}
      for i=1,80 do lines[i] = "line " .. i end
      api.nvim_buf_set_lines(0,0,-1,false,lines)
      vim.cmd("normal! 42Gzt")
      view = vim.fn.winsaveview()
    ]])
    remote("y")
    child.lua([[api.nvim_buf_set_name(dest, "renamed")]])
    child.type_keys("iw")
    restored(origin)
    assert.same("foo", child.fn.getreg("0"))
    assert.same({ 2, 2 }, child.api.nvim_win_get_cursor(child.lua("return target")))
    assert.same(child.lua("return view.topline"), child.fn.winsaveview().topline)
    assert.same({ 42, 0 }, child.api.nvim_win_get_cursor(origin))
    clean()
  end)

  it("cancels a closed destination before a motion can edit the origin", function()
    remote("d")
    child.lua("api.nvim_win_close(target, true)")
    if child.fn.mode(1) == "no" then
      child.type_keys("iw")
    end
    unchanged()
    restored(origin)
    clean()
  end)

  it("finishes a change after the origin closes, including Ctrl-C", function()
    remote("c")
    child.type_keys("iwnew")
    child.lua("api.nvim_win_close(origin, true)")
    child.type_keys("<C-c>")
    assert.same("new bar", child.api.nvim_get_current_line())
    assert.same("n", child.fn.mode())
    clean()
  end)

  it("respects focus chosen by a TextYankPost callback", function()
    child.lua([[
      api.nvim_create_autocmd("TextYankPost", { once = true, callback = vim.schedule_wrap(function()
        vim.cmd("new")
        other = api.nvim_get_current_win()
      end) })
    ]])
    remote("y")
    child.type_keys("iw")
    assert.same(child.lua("return other"), child.api.nvim_get_current_win())
    clean()
  end)

  it("guards the entire register and count while replaying typeahead", function()
    child.lua([[
      -- Change buffers after the opening quote, before the count and d.
      local ns = api.nvim_create_namespace("test_replay_prefix")
      vim.on_key(function(key, typed)
        if api.nvim_get_current_win() == target and key == "a" and typed == "" then
          vim.on_key(nil, ns)
          api.nvim_win_set_buf(target, draft)
        end
      end, ns)
    ]])
    child.type_keys(label('"a2d') .. "iw")
    restored(origin)
    assert.same(child.lua("return draft"), child.lua("return api.nvim_win_get_buf(target)"))
    unchanged()
    clean()
  end)

  it("rejects a stale label if hiding the prompt edits the destination", function()
    local key = label("d")
    child.lua([[
      api.nvim_create_autocmd("WinClosed", {
        pattern = tostring(require("flash.prompt").win),
        once = true,
        callback = function() api.nvim_buf_set_lines(dest, 0, 1, false, { "fresh words" }) end,
      })
    ]])
    child.type_keys(key .. "iw")
    restored(origin)
    assert.same("fresh words", child.lua("return snapshot().lines[1]"))
    assert.same("origin", child.api.nvim_get_current_line())
    clean()
  end)

  it("rejects a replacement even when buffer events are suppressed", function()
    remote("d")
    child.lua([[vim.cmd("noautocmd buffer " .. draft)]])
    if child.fn.mode(1) == "no" then
      child.type_keys("iw")
    end
    restored(origin)
    unchanged()
    clean()
  end)

  it("discards a queued motion if entering operator-pending replaces the buffer", function()
    child.lua([[
      api.nvim_create_autocmd("ModeChanged", {
        pattern = "*:no",
        callback = function()
          if api.nvim_get_current_win() == target then
            api.nvim_win_set_buf(target, draft)
            return true
          end
        end,
      })
    ]])
    child.type_keys(label("c") .. "iwnew<Esc>")
    restored(origin)
    unchanged()
    clean()
  end)

  it("keeps a Lua text object's temporary Normal mode inside the operation", function()
    child.lua([[vim.keymap.set("o", "T", function() vim.cmd("normal! viw") end)]])
    remote("d")
    child.type_keys("T")
    restored(origin)
    assert.same(" bar", child.lua("return snapshot().lines[1]"))
    assert.same("origin", child.api.nvim_get_current_line())
    clean()
  end)

  it("leaves the next native operator alone after a queued cancellation", function()
    child.type_keys(label('"a2d') .. "<Esc>d")
    assert.same("no", child.fn.mode(1))
    assert.same(origin, child.api.nvim_get_current_win())
    child.type_keys("iw")
    assert.same("", child.api.nvim_get_current_line())
    assert.same("foo bar", child.lua("return snapshot().lines[1]"))
    clean()
  end)

  it("records the original keys and runs consecutive operations from a macro", function()
    child.type_keys("qq")
    local key = label('"ay')
    child.type_keys(key .. "iwq")
    restored(origin)
    assert.same('"ayrfo' .. key .. "iw", child.fn.getreg("q"))
    child.type_keys("3@q")
    restored(origin)
    assert.same(4, child.lua("return #snapshot().events"))
    assert.same("foo", child.fn.getreg("a"))
    assert.same("origin", child.api.nvim_get_current_line())
    clean()
  end)

  it("never replays a Visual prefix in Normal mode after a callback cancels the selection", function()
    child.lua([[
      vim.keymap.set("o", "r", function() require("flash").remote({ jump = { pos = "range" } }) end)
      api.nvim_create_autocmd("ModeChanged", {
        pattern = "*:v",
        once = true,
        callback = vim.schedule_wrap(function() vim.cmd("normal! " .. vim.keycode("<Esc>")) end),
      })
    ]])
    child.type_keys(label('"ad'))
    restored(origin)
    unchanged()
    clean()
  end)

  it("preserves queued change text after a Visual range and restores before the next edit", function()
    child.lua([[vim.keymap.set("o", "r", function() require("flash").remote({ jump = { pos = "range" } }) end)]])
    child.type_keys(label('"ac') .. "new<Esc>x")
    restored(origin)
    assert.same("newo bar", child.lua("return snapshot().lines[1]"))
    assert.same("rigin", child.api.nvim_get_current_line())
    assert.same("fo", child.fn.getreg("a"))
    clean()
  end)

  it("stops queued replacement text if InsertEnter replaces the destination", function()
    child.lua([[
      api.nvim_create_autocmd("InsertEnter", { once = true, callback = function()
        api.nvim_win_set_buf(target, draft)
      end })
    ]])
    remote("c")
    child.type_keys("iwnew<Esc>")
    restored(origin)
    -- The intended change already removed foo when InsertEnter ran.
    assert.same(" bar", child.lua("return snapshot().lines[1]"))
    assert.same("precious other draft", child.lua("return api.nvim_buf_get_lines(draft, 0, 1, false)[1]"))
    clean()
  end)

  it("does not wake an idle change while waiting for Insert input", function()
    remote("c")
    child.type_keys("iw")
    child.lua([[
      idle = 0
      counter = api.nvim_create_autocmd("SafeState", {callback = function() idle = idle + 1 end})
    ]])
    vim.uv.sleep(40)
    assert.is_true(child.lua("api.nvim_del_autocmd(counter); return idle < 20"))
    child.type_keys("<Esc>")
    restored(origin)
    clean()
  end)

  it("cancels the queued delete when a scheduled callback moves off the match", function()
    child.lua([[
      api.nvim_create_autocmd("WinEnter", { once = true, callback = vim.schedule_wrap(function()
        api.nvim_win_set_cursor(target, {1, 4})
      end) })
    ]])
    child.type_keys(label("d") .. "iw")
    restored(origin)
    unchanged()
    clean()
  end)

  for _, missing in ipairs({ '"', "a", "2", "d" }) do
    it("does not run a partial replay when another listener consumes " .. missing, function()
      child.lua(
        [[
        local missing = ...
        local ns = api.nvim_create_namespace("test_interrupted_prefix")
        vim.on_key(function(key, typed)
          if api.nvim_get_current_win() == target and key == missing and typed == "" then
            vim.on_key(nil, ns)
            return ""
          end
        end, ns)
      ]],
        { missing }
      )
      child.type_keys(label('"a2d') .. "iw")
      restored(origin)
      unchanged()
      clean()
      child.type_keys("yiw")
      assert.same("origin", child.fn.getreg("0"))
    end)
  end

  it("unwinds a discarded operator after a count without waiting for more input", function()
    child.lua([[
      local ns = api.nvim_create_namespace("test_interrupted_count")
      vim.on_key(function(key, typed)
        if api.nvim_get_current_win() == target and key == "d" and typed == "" then
          vim.on_key(nil, ns)
          return ""
        end
      end, ns)
    ]])
    child.type_keys(label('"a2d'))
    restored(origin)
    unchanged()
    clean()
  end)

  it("exposes the original register and count to a mapped motion", function()
    child.lua([[
      vim.keymap.set("o", "T", function()
        prefix = {vim.v.register, vim.v.count}
        return "iw"
      end, {expr=true})
    ]])
    remote('"a2y')
    child.type_keys("T")
    restored(origin)
    assert.same({ "a", 2 }, child.lua("return prefix"))
    assert.same("foo ", child.fn.getreg("a"))
    clean()
  end)

  it("allows a late Visual refresh before the first replay byte", function()
    child.lua([[
      vim.keymap.set("o", "r", function() require("flash").remote({ jump = { pos = "range" } }) end)
      api.nvim_create_autocmd("ModeChanged", {
        pattern = "*:v",
        once = true,
        callback = vim.schedule_wrap(function()
          -- Run after Flash queues the prefix, before typeahead is read.
          vim.schedule(function()
            vim.cmd("noautocmd normal! " .. vim.keycode("<C-g><C-g>"))
          end)
        end),
      })
    ]])
    child.type_keys(label('"ay'))
    restored(origin)
    assert.same("fo", child.fn.getreg("a"))
    clean()
  end)
end)
