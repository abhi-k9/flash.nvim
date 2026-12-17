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
