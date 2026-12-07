# brief.nvim

A **code-first prompt composer** for Neovim that bridges your editor to CLI coding agents (`claude`, `codex`, `pi`, `agy`, `aider`, `opencode`, etc.) running in another terminal pane.

No in-editor chat window, no API keys, no LLM HTTP client — just fast, composable, Vim-native prompt crafting.

## Why?

When you already run a coding agent in a side pane, you don't want a second chat UI inside Neovim. You want to:

1. **Quick-send** a visual selection, treesitter function, or diagnostic in 3 keystrokes.
2. **Stack context across files** into a persistent markdown composer buffer — like `git add` + `git commit` for prompts.
3. **Drop inline review notes** right on code ranges as you read, then send everything together with one overarching instruction.
4. **Stay lightweight**: auto-switch between inline fenced snippets (short or modified code) and `file:start-end` references (large clean files), with one-key expand/collapse inside the composer.

## Requirements

- Neovim 0.10+
- Zero plugin dependencies

## Installation

### [lazy.nvim](https://github.com/folke/lazy.nvim)

```lua
{
  "saiashirwad/brief.nvim",
  opts = {},
}
```

## Workflows

### 1. Quick one-shot
Select code (or place cursor inside a function/method/class) → press `<leader>pp` → type your prompt at the top of the split → press `<C-s>` (or `:wq`).

<p align="center">
  <img src="assets/demo-quick-send.svg" alt="Quick send workflow in Rex: select lines in Neovim, press leader-pp to open the composer split, type a question, and press Ctrl-s to send it straight to Claude Code" width="760">
</p>

### 2. Multi-file stacking & inline notes
1. In `auth.ts`, place cursor inside `verifySession` and press `<leader>pa` (*stage*). You stay in your buffer; gutter signs and virtual text mark the staged lines.
2. Jump to `middleware.ts`, select an error branch, press `<leader>pn` (*note*), and type *"return 401 instead of throwing"*.
3. On a diagnostic, press `<leader>dp` or run `:Brief diag workspace`.
4. Press `<leader>po` to open the persistent composer, review/edit your assembled prompt, and hit `<C-s>` to send.

<p align="center">
  <img src="assets/demo-stacking.svg" alt="Multi-file stacking workflow in Rex: stage code with leader-pa, attach an inline note with leader-pn, stage a diagnostic with leader-dp, open the persistent composer with leader-po, and send all 3 blocks together to Claude Code" width="760">
</p>

### 3. Smart references & paste-only
Large clean selections stage as compact `file:start-end` references so you don't bloat the prompt. Press `ge` on any reference line inside the composer to expand it inline (or collapse it back), and `<leader>S` to paste into your agent **without** pressing Enter.

<p align="center">
  <img src="assets/demo-expand.svg" alt="Smart references and paste-only workflow in Rex: toggle file:start-end reference and fenced code block with ge, then paste into Claude Code without Enter using leader-S" width="760">
</p>

### Composer buffer keymaps

Inside the `brief://composer` markdown buffer:

| Key | Mode | Action |
| --- | --- | --- |
| `<C-s>` or `:w` / `:wq` | `n`, `i` | Send prompt to coding agent (and clear draft) |
| `<leader>S` | `n` | Paste into agent pane **without** pressing Enter |
| `q` | `n` | Hide composer window (keeps draft intact) |
| `X` | `n` | Clear draft and close window |
| `ge` | `n` | Expand `file:start-end` reference into fenced snippet (or collapse back) |
| `gf` / `gd` | `n` | Jump to the `file:start-end` source location |
| `gp` | `n` | Pick and pin a target agent pane |

## Default Keymaps

Set `keymaps = false` (or set individual keys to `false`) to disable defaults.

| Key | Mode | Action |
| --- | --- | --- |
| `<leader>pp` | `n`, `x` | Quick-send selection / treesitter node / line |
| `<leader>pa` | `n`, `x` | Stage selection / treesitter node / line without leaving buffer |
| `<leader>pn` | `n`, `x` | Stage with an inline review note |
| `<leader>po` | `n` | Toggle persistent composer window |
| `<leader>px` | `n` | Clear staged draft and source marks |
| `<leader>dp` | `n` | Stage line diagnostics and open composer |
| `<leader>dP` | `n` | Stage buffer diagnostics and open composer |
| `<leader>pg` | `n` | Stage git hunk at cursor |
| `<leader>pq` | `n` | Stage quickfix list |
| `<leader>pt` | `n` | Pick and prepend a prompt template |
| `<leader>ph` | `n` | Pick and reload a previously sent prompt from history |
| `<leader>pP` | `n` | Pin a target agent pane for this session |

### Optional operator-pending mappings

```lua
local brief = require("brief")
vim.keymap.set("n", "gp", brief.operator("send"), { expr = true, desc = "Brief send motion" })
vim.keymap.set("n", "ga", brief.operator("add"), { expr = true, desc = "Brief stage motion" })
vim.keymap.set("n", "gn", brief.operator("note"), { expr = true, desc = "Brief note motion" })
```

## Commands

All functionality is available via `:Brief <subcommand>` with tab completion and range support:

- `:Brief` / `:Brief toggle` / `:Brief open`
- `:[range]Brief send` — stage range and open composer
- `:[range]Brief add` — stage range without opening composer
- `:[range]Brief note [text]` — stage range with inline note
- `:Brief clear` — clear composer and source marks
- `:Brief paste` — paste composer to agent without Enter
- `:Brief diag [line|buf|workspace]` — stage diagnostics
- `:Brief git [hunk|diff|staged]` — stage git diff context
- `:Brief qf` — stage quickfix list
- `:Brief buffers` — stage list of open buffer paths
- `:Brief template [name]` — prepend a named template
- `:Brief history` — reload a sent prompt from history
- `:Brief pin` / `:Brief unpin` — pin or unpin target agent pane

## Supported Terminal Backends

Auto-detected in order (or set explicitly via `backend = "..."`):

1. **Rex** (`REX_BLOCK` + `rex` CLI, bracketed-paste aware)
2. **tmux** (`TMUX` + `tmux load-buffer` / `paste-buffer -p`)
3. **Kitty** (`KITTY_WINDOW_ID` + `kitten @ send-text --bracketed-paste=auto`)
4. **WezTerm** (`WEZTERM_PANE` + `wezterm cli send-text`)
5. **Ghostty** (`TERM_PROGRAM=ghostty` + macOS JXA AppleScript)
6. **Neovim `:terminal`** (built-in terminal buffers running a matching agent)
7. **Clipboard** (`+` register fallback)

If multiple matching agents are open, `brief.nvim` prompts with `vim.ui.select` — or use `<leader>pP` / `:Brief pin` to pin one for your session.

## Statusline Integration

`require("brief").status()` returns `""` when idle, or e.g. `"brief:3 @claude"` when items are staged or an agent is pinned:

```lua
-- lualine.nvim example
lualine_x = {
  { function() return require("brief").status() end },
}
```

## Configuration

```lua
require("brief").setup({
  backend = "auto", -- "auto" | "rex" | "tmux" | "kitty" | "wezterm" | "ghostty" | "nvim_term" | "clipboard"
  agents = {
    "claude", "codex", "pi", "agy", "antigravity",
    "opencode", "opencode2", "kimi", "aider", "goose", "amp", "prime-agent",
  },
  search_all_tabs = true,       -- fall back to other tabs if no agent is in the current tab
  submit = true,                -- press Enter after pasting
  focus_on_send = false,        -- focus the agent pane after sending
  clipboard_fallback = true,    -- copy to '+' register if no agent pane is found
  target_kinds = { "function", "method", "class", "impl_item", "struct_item" },
  history_limit = 50,
  format = {
    mode = "auto",              -- "auto" | "snippet" | "reference"
    auto_max_lines = 25,        -- auto mode inlines <= 25 lines (and modified buffers), references larger clean files
    reference_format = "%s:%d-%d", -- e.g. "@%s#L%d-%d"
  },
  composer = {
    position = "botright",      -- "botright" | "topleft" | "vertical" | "float"
    height = 16,
    width = 80,
    insert_on_open = true,
    clear_on_send = true,
    signs = true,
    virtual_text = true,
    sign_text = "┃",
  },
  templates = {
    review = "Review the following code for bugs, edge cases, and readability improvements:",
    explain = "Explain how the following code works and any subtle assumptions it makes:",
    fix = "Diagnose and fix the issue in the following code:",
    tests = "Write focused unit tests covering the main behavior and edge cases of:",
    refactor = "Refactor the following code for clarity without changing behavior:",
  },
})
```

## Testing

```sh
nvim --headless -u NONE -c "set rtp+=." -l tests/run.lua
```

## License

MIT
