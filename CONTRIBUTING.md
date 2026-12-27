# Working on flash.nvim

## Try a jump from a local checkout

Clone the fork and open one of its source files in a clean Neovim session.
Putting the checkout first on the runtime path makes Neovim load the Lua files
you are editing. This example works without a plugin manager.

```sh
git clone https://github.com/abhi-k9/flash.nvim.git
cd flash.nvim
nvim --clean --cmd 'set runtimepath^=.' lua/flash/commands.lua
```

Run `:lua require("flash").jump()`, type `function`, then type a label
beside one of the definitions. The cursor should land on the first byte of
that occurrence. Run the command again and press `Esc` to cancel. Restart
this clean session after editing a module so Lua loads the new version.

## Follow a jump through the code

1. A keymap calls `require("flash").jump()`. [commands.lua](lua/flash/commands.lua)
   asks [repeat.lua](lua/flash/repeat.lua) for the session. A fresh session
   resolves its options in [config.lua](lua/flash/config.lua) and creates a
   pattern, a cache, and a labeler in [state.lua](lua/flash/state.lua).
2. `State:step()` reads a key. When the input grows by one character,
   `State:check_jump()` first tries the labels the user saw. If the key
   continues the search, [pattern.lua](lua/flash/search/pattern.lua) builds
   the regex for the new input.
3. [cache.lua](lua/flash/cache.lua) requests matches for each eligible window.
   [search/init.lua](lua/flash/search/init.lua) uses Neovim's `searchpos()`.
   A custom matcher takes the path through [matcher.lua](lua/flash/search/matcher.lua),
   which normalizes its ranges and orders them for navigation.
4. `State:_update()` combines the ranges, resolves closed folds and picks the
   current target. [labeler.lua](lua/flash/labeler.lua) assigns keys and
   [highlight.lua](lua/flash/highlight.lua) draws the matches and labels.
5. Typing a label selects its match. With the default action,
   [jump.lua](lua/flash/jump.lua) moves the cursor or applies the pending
   operator. A custom `action(match, state)` takes over at this point.

To inspect the third and fourth steps, run these commands in the same file.
`State.new()` performs its first update immediately, so you can inspect a
session without waiting inside its input loop.

```vim
:lua FlashDemo = require("flash.state").new({ pattern = "function" })
:lua vim.print(FlashDemo.results[1])
:lua FlashDemo:hide()
```

The match's `win` is a window ID. Its `pos` and `end_pos` use **one-based
rows and zero-based byte columns**. Both endpoints are inclusive. For example,
in `éx` the single-character match for `x` starts and ends at column 2.
Treesitter supplies zero-based rows and an exclusive end. Its adapter makes
that conversion before passing ranges to the rest of Flash.

## Rendering a shared buffer

By default the first eligible window owns a buffer range. For
`search.window_labels`, the window ID scopes both range deduplication and
the grouping of virtual text at a byte. The labeler already reserves keys
by window and position. Check literal continuations once per buffer per
update. Custom patterns and regexes with window atoms can need separate checks.

The existing decoration provider updates live sessions in `on_start`.
The session prepares marks once per changed view or input, then `on_win`
replays only that window's marks if its buffer still matches. They expire
after redraw. Hiding a session drops its lists and requests fresh screen
lines. The default renderer clears the persistent marks it wrote to buffers.

[Upstream #444](https://github.com/folke/flash.nvim/pull/444) proposed
scoping namespaces to windows. Only inline virtual text needs this. On
Neovim 0.12 and 0.13, ephemeral marks alone produce no inline text. An
unrelated persistent inline mark can make the text appear, but the cursor
and wrapping calculations still miss its width.

[inline.lua](lua/flash/inline.lua) uses the experimental `:help nvim__ns_set()`
and reads back `nvim__ns_get()` before assigning keys. A failed or ambiguous
scope releases all reservations and selects the shared renderer for the
session. Each view keeps its verified namespace while the window and buffer
stay the same. Clear its marks in the original buffer before removing the
scope and returning the anonymous namespace to the pool. Neovim cannot
delete namespaces, so never allocate one per successive window ID.

`S` matches only around the active cursor. `R` searches eligible windows.
Run `./scripts/test tests/search/windows_spec.lua` with an attached child UI
to check both paths, including a remote yank, wrapped text, fallback and
cleanup when a buffer changes or a split closes.

## Find the right module and test

All module paths below are relative to `lua/flash/`.

| When you change | Read | Exercise |
| --- | --- | --- |
| Mode defaults or option precedence | `config.lua` merges inherited modes before per-call overrides. | `tests/config_spec.lua` includes a chain and a cycle of modes. |
| Search patterns, counts, or bounds | `search/pattern.lua`, `search/init.lua`, `search/pos.lua`. Input length counts characters, while buffer positions count bytes. | `tests/search/search_spec.lua`, `tests/unicode_spec.lua` |
| Redraws and window changes | `cache.lua` keeps one match list per window in each session. `highlight.lua` tracks which buffers need their extmarks cleared, including those whose windows closed. | `tests/search/view_spec.lua` covers window removal and independent sessions. |
| Custom matchers | `search/matcher.lua` defines the input range and optional label fields. | `tests/search/matcher_spec.lua` covers ordering, overlapping bounds, and wrapping. |
| Label placement and rendering | `labeler.lua` withholds labels that could extend a pattern. `highlight.lua` combines labels at a shared byte. `rainbow.lua` assigns colors for nested ranges. | `tests/search/labels_spec.lua` exercises conflicting keys and folded matches. |
| Search while typing `/` or `?` | `plugins/search.lua` handles command-line events. The redraw callback in `state.lua` keeps the previous labels available until it can interpret the next key. `hacks.lua` reads Neovim's internal match bounds. | `tests/search/cmdline_spec.lua` reads a label from the screen and types it. |
| Character motions and repeats | `plugins/char.lua` handles the motion, repeat keys, and cursor events during animated scrolling. | `tests/char_spec.lua` compares mapped deletes with native Neovim motions. |
| Treesitter selections and remote operators | `plugins/treesitter.lua` builds nested ranges. `jump.lua` selects a range or replays the operator in its destination window. | `tests/treesitter_spec.lua` checks range labels and register types. `tests/search/jump_spec.lua` exercises operator mappings and window restoration. `tests/search/remote_spec.lua` compares register contents, clipboard writes and `TextYankPost` with native operations in an attached UI. |

## Follow a remote operator

With `dr`, the first `d` is pending in the origin. After the label,
`jump.lua` cancels that operator, moves to the target and replays the
register, count and operator as literal keys. Neovim handles the motion,
including mapped text objects. For a Treesitter range, the selection
already supplies the motion.

Keep the window, buffer and change counter from the match's cache snapshot.
A callback can replace the buffer in the same split, including between
keys of a replay. A change entering Insert mode advances the change
counter itself, so only the window and buffer identities still apply.
`util.lua` saves each split's view separately, even for two views of one
buffer.

Run `./scripts/test tests/search/remote_spec.lua` after changing this path.
Exercise both a label and motion in one input batch and a motion sent
after Neovim reports operator-pending mode. Check the next native command
too. An obsolete key listener can interfere with an unrelated operation.

## Run the tests

From the repository root, use Bash, Git, tar and a supported Neovim build
with LuaJIT. CI tests 0.12.0, 0.12.7 and 0.13.0. It checks formatting with
StyLua 2.7.0.

```sh
./scripts/test tests/treesitter_spec.lua
./scripts/test
stylua --check lua scripts tests
```

The first run fetches pinned Lua sources for mini.test, luassert and say.
The docs command fetches lazy.nvim separately. Both commands use a clean
Neovim session and keep dependencies under `.tests/`. Delete that directory
to rebuild the cache. After the first run, use `LAZY_OFFLINE=1 ./scripts/test`
to verify that the cache is complete.

To update a dependency, review the upstream changes and replace its commit
in `scripts/test` or `scripts/docs`. Run the command again to populate a
fresh directory for that commit. The runner loads only the Lua sources.

Use [the buffer fixture](tests/buffer.lua) for short text examples. It trims
the indentation of each line. Set the buffer lines directly when whitespace
is part of the expected result.

For a matcher change, add a small buffer fixture and assert the returned
ranges. For behavior that depends on mappings, redraws, or operator-pending
mode, use a child Neovim with an attached UI so input follows the same path
as an interactive session. The two approaches appear side by side in
[the Treesitter tests](tests/treesitter_spec.lua).

To measure search updates, run the same workload against both checkouts
with the same Neovim executable. Each run warms up the matcher, alternates
two patterns, and reports the median of 51 updates. Use `dense` for a window
with many text matches, `sparse` for a 100,000-line buffer with one match,
`treesitter` for node labels around the dense matches, or `buffers` to measure
a single visible match with 1,000 other buffers loaded. Buffer creation
happens before timing starts.

```sh
nvim --clean -l scripts/bench-search.lua dense
nvim --clean -l scripts/bench-search.lua dense /path/to/baseline-checkout
```

## Open a pull request

Give the title a type, a scope in parentheses, and a short description
starting with a lowercase letter. For example, use `fix(search): keep labels
stable when a split closes`. The PR Title check runs again when you edit the
title or push a commit.

GitHub counts added and deleted lines together to assign a size label.
The cutoffs are `size/xs` for 0–2 lines, `size/s` for 3–9, `size/m` for
10–49, `size/l` for 50–99, and `size/xl` for 100 or more. The labeler runs
after the title check and preserves other labels.

## Update the README and Vim help

Edit usage prose and examples in `README.md`. The marked `setup` and `config`
blocks are generated from `M.suggested()` in `scripts/docs.lua` and
`defaults` in `lua/flash/config.lua`. After editing either source, run
`./scripts/docs` to refresh the README.

Generate `doc/flash.nvim.txt` from the finished README with Pandoc and a
checkout of [panvimdoc](https://github.com/kdheepak/panvimdoc). The commands
below assume the two repositories are side by side.

```sh
../panvimdoc/panvimdoc.sh --project-name flash.nvim --input-file README.md \
  --vim-version Neovim --description 'flash.nvim docs' --demojify true --treesitter true
nvim --clean --cmd 'set runtimepath^=.' +'helptags doc' +'help flash.nvim-flash.nvim-usage'
```

Review the README and Vim help diffs together. The help tags generated locally
are ignored by Git.
