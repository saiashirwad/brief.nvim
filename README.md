<h1 align="center">brief.nvim</h1>

<p align="center">
  Code-first prompt composer for Neovim and CLI coding agents (<code>claude</code>, <code>codex</code>, <code>pi</code>, <code>agy</code>, <code>aider</code>, …).
</p>

<p align="center">
  <img src="assets/demo-quick-send.svg" alt="Quick send in Rex: select code in Neovim, press leader-pp, type a prompt, and press Ctrl-s to send to Claude Code" width="760">
</p>

## Install

Requires Neovim 0.10+. Zero dependencies.

```lua
-- lazy.nvim
{ "saiashirwad/brief.nvim", opts = {} }

-- vim.pack
vim.pack.add({ "https://github.com/saiashirwad/brief.nvim" })
require("brief").setup({})
```

## Stack across files

Stage selections (`<leader>pa`), inline notes (`<leader>pn`), and diagnostics (`<leader>dp`) into a persistent markdown composer (`<leader>po`), then send everything together.

<p align="center">
  <img src="assets/demo-stacking.svg" alt="Stage code across files with leader-pa, attach inline notes with leader-pn, stage diagnostics with leader-dp, and send all together from the composer" width="760">
</p>

## References ↔ snippets & paste-only

Large clean files stage as compact `file:start-end` references. Press `ge` in the composer to expand/collapse inline, or `<leader>S` to paste without pressing Enter.

<p align="center">
  <img src="assets/demo-expand.svg" alt="Toggle file:start-end references and fenced code blocks with ge, and paste without pressing Enter using leader-S" width="760">
</p>

## Keymaps

| Key | Action |
| --- | --- |
| `<leader>pp` | Quick-send selection / function / line |
| `<leader>pa` / `<leader>pn` | Stage / stage with inline note |
| `<leader>po` / `<leader>px` | Toggle composer / clear draft |
| `<leader>dp` / `<leader>dP` | Stage line / buffer diagnostics |
| `<leader>pg` / `<leader>pq` | Stage git hunk / quickfix list |
| `<leader>pt` / `<leader>ph` | Prompt templates / history |
| `<leader>pP` | Pin target agent pane |

Inside `brief://composer`: `<C-s>` send · `<leader>S` paste only · `ge` expand/collapse · `gf` jump to source · `q` hide · `X` clear.

All actions are also under `:Brief` (`:help brief`).

## Backends

Auto-detected: **Rex** → **tmux** → **Kitty** → **WezTerm** → **Ghostty** → **`:terminal`** → **clipboard**.

Statusline component: `require("brief").status()`.

## License

MIT
