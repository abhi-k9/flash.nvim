# Working on flash.nvim

## Follow a jump through the code

Start with the command or key sequence that reproduces the behavior.

| When you change | Start here | What to check |
| --- | --- | --- |
| A public command or mode default | `lua/flash/commands.lua`, `lua/flash/config.lua` | Commands combine per-call options with mode defaults. A resumed jump can reuse the state saved by `repeat.lua`. |
| Which targets receive labels | `lua/flash/state.lua`, `cache.lua`, `labeler.lua` in the same directory | The cache fetches matches per window. The state deduplicates buffer ranges, resolves closed folds and the current target, then labels and highlights the results. |
| Search while typing `/` or `?` | `lua/flash/plugins/search.lua` and the decoration provider in `lua/flash/state.lua` | Incsearch may scroll before `CmdlineChanged`. The next key can refer to a label drawn in the previous viewport. |
| Character motions and repeats | `lua/flash/plugins/char.lua` | Test a new motion, a repeat, and a jump that scrolls. Smooth scrolling can produce several cursor-move events for one keypress. |
| Treesitter selections and remote operators | `lua/flash/plugins/treesitter.lua`, `lua/flash/jump.lua` | The matcher converts parser ranges into inclusive Flash positions. The jump code chooses Visual or Visual Line mode there, including when replaying a pending operator in another window. |

For range changes, check what ends up in the register as well as where the
cursor lands. Two yanks can collect the same text and still paste differently
because one register is linewise. The cross-window tests in
`tests/treesitter_spec.lua` exercise the mapping and check the restored window.

## Run the tests

Run these commands from the repository root. The test bootstrap uses Neovim,
Git and curl to install lazy.nvim and its test dependencies under `.tests/`.
Neovim 0.11.6 and 0.12.7 are known working test environments. On Linux the
Lua test dependency build may need a C toolchain and readline development
headers.

```sh
./scripts/test tests/treesitter_spec.lua
./scripts/test
stylua --check lua
```

Use `tests/search/cmdline_spec.lua` as an example when event order matters. It
attaches a UI to a child Neovim, reads the label on screen, types it, and
checks the resulting cursor position.

To measure search updates, run the same workload against both checkouts
with the same Neovim executable. Each run warms up the matcher, alternates
two patterns, and reports the median of 51 updates. Use `dense` for a window
with many text matches, `sparse` for a 100,000-line buffer with one match,
or `treesitter` for node labels around the dense matches.

```sh
nvim --clean -l scripts/bench-search.lua dense
nvim --clean -l scripts/bench-search.lua dense /path/to/baseline-checkout
```

## Update the README and Vim help

Edit usage prose and examples in `README.md`. The marked `setup` and `config`
blocks are generated from `M.suggested()` in `lua/flash/docs.lua` and
`defaults` in `lua/flash/config.lua`. After editing either source, run
`./scripts/docs` to refresh the README.

Generate `doc/flash.nvim.txt` from the finished README with Pandoc and a
checkout of panvimdoc. The commands below assume the two repositories are
side by side. [panvimdoc](https://github.com/kdheepak/panvimdoc)

```sh
../panvimdoc/panvimdoc.sh --project-name flash.nvim --input-file README.md \
  --vim-version Neovim --description 'flash.nvim docs' --demojify true --treesitter true
nvim --clean --cmd 'set runtimepath^=.' +'helptags doc' +'help flash.nvim-flash.nvim-usage'
```

Review the README and Vim help diffs together. The help tags generated locally
are ignored by Git.
