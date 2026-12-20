local Config = require("flash.config")
local assert = require("luassert")

describe("config", function()
  before_each(function()
    Config.setup()
  end)

  it("processes modes", function()
    Config.setup({ modes = { foo = { bar = true } } })
    assert.is_true(Config.modes.foo.bar)
    assert.is_true(Config.get({ mode = "foo" }).bar)
  end)

  it("processes modes recursively", function()
    Config.setup({
      modes = {
        foo = { mode = "bar" },
        bar = { field = true, mode = "foo" },
      },
    })
    assert.is_true(Config.get({ mode = "foo" }).field)
    assert.is_true(Config.get({ mode = "bar" }).field)
  end)

  it("processes modes recursively in correct order", function()
    Config.setup({
      modes = {
        a = { mode = "b", v = "a" },
        b = { mode = "c", v = "b" },
        c = { v = "c" },
      },
    })
    assert.same("d", Config.get({ mode = "a", v = "d" }).v)
    assert.same("a", Config.get({ mode = "a" }).v)
    assert.same("b", Config.get({ mode = "b" }).v)
  end)

  it("evaluates motion callbacks on each use without replacing them", function()
    local hide = false
    local char = {
      autohide = function()
        return hide
      end,
    }
    Config.setup({ modes = { char = char } })
    assert.is_falsy(Config.get("char").autohide)
    hide = true
    assert.is_true(Config.get("char").autohide)
    assert.same("function", type(Config.modes.char.autohide))
  end)

  it("isolates a command's list options from setup and caller data", function()
    local exclude = { "scratch" }
    Config.setup({ search = { exclude = exclude } })
    local opts = Config.get({
      config = function(command)
        table.insert(command.search.exclude, "extra")
      end,
    })
    assert.same({ "scratch", "extra" }, opts.search.exclude)
    assert.same({ "scratch" }, Config.search.exclude)
    assert.same({ "scratch" }, exclude)
  end)

  it("does not change the caller's mode when applying setup", function()
    local opts = { mode = "remote" }
    Config.setup(opts)
    assert.same("remote", opts.mode)
    assert.is_false(Config.remote_op.motion)
  end)

  it("can turn off character motions even with an empty key list", function()
    Config.setup({ modes = { char = { keys = {} } } })
    local active = vim.on_key()
    Config.setup({ modes = { char = { enabled = false } } })
    assert.same(active - 1, vim.on_key())
    Config.setup()
  end)

  it("unmaps only Flash's own keys when changing modes", function()
    local user = function() end
    vim.keymap.set("n", "f", user)
    Config.setup({ modes = { char = { enabled = false } } })
    local current = vim.fn.maparg("f", "n", false, true).callback
    local remaining = { vim.fn.maparg("f", "o"), vim.fn.maparg("T", "x"), vim.fn.maparg(";", "n") }
    vim.keymap.del("n", "f")
    Config.setup()
    assert.same(user, current)
    assert.same({ "", "", "" }, remaining)
  end)
end)
