# chronicle.nvim

A modern, zero-dependency floating two-pane undo history viewer for Neovim.

<img width="1650" height="836" alt="image" src="https://github.com/user-attachments/assets/b76ee18a-51f7-4c51-a4db-d462b0239c99" />

## Features

- **Floating two-pane modal**: Curved Unicode graph on the left, live Delta-style diff preview on the right.
- **Two visual styles**: `"compact"` (dense 1-line rows) and `"timeline"` (airy vertical rail connectors + `#seq` tags).
- **Color-coded branches & semantic icons**: Current (`●`), saved (`◆`), branch heads (`◎`), and curved merge rails (`│`, `─`, `╯`, `┴`).
- **Treesitter symbol labels & diffstats**: Each state shows `+added -removed` counts, the enclosing Treesitter symbol (or changed snippet), right-aligned timestamps, and an optional far-right 5-block proportional diff bar (`▪▪▪▪▪`).
- **Delta-style diff preview**: Clean code lines with Treesitter syntax highlighting, line-number + sign gutters, hunk headers, and token-level inline diff highlights.
- **Async chunked enrichment**: Opens immediately and computes diffstats + Treesitter symbols in non-blocking chunks in memory.
- **Two diff modes**: Toggle between *vs parent* and *vs current* with `<Tab>`.

## Installation (lazy.nvim)

```lua
{
  dir = "/mnt/Dev/development/personal/chronicle.nvim",
  cmd = { "Chronicle", "ChronicleToggle", "ChronicleOpen", "ChronicleClose" },
  keys = {
    { "<leader>U", "<cmd>ChronicleToggle<CR>", desc = "Toggle Chronicle" },
  },
  opts = {},
}
```

## Full Configuration (Defaults)

```lua
require("chronicle").setup({
  -- Visual style:
  --   "compact"  -> dense 1-line rows
  --   "timeline" -> airy rail connectors between nodes + #seq tag
  style = "compact",

  -- Show proportional 5-block green/red diff bar (`▪▪▪▪▪`) on the far right
  show_diff_bar = true,

  -- Position of +added -removed diffstat: "left" or "right"
  diffstat_position = "left",

  -- Tag matching undo state with [git] (or pin git HEAD at bottom if outside undo history)
  show_git_head = true,

  -- Layout dimensions (fraction of Neovim editor size)
  width = 0.86,
  height = 0.80,
  tree_width_ratio = 0.40,

  -- Border style:
  --   "rounded" | "single" | "bold" | "double" | "solid" | "padded" | "shadow" | "none"
  --   or any custom 8-element border table
  border = "rounded",

  -- Initial diff mode:
  --   "parent"  -> delta of this edit vs its parent state
  --   "current" -> cumulative delta vs the current buffer
  diff_mode = "parent",

  -- Lines of surrounding context shown around each diff hunk
  diff_context = 3,

  -- Async metadata chunking (diffstats + Treesitter symbols)
  chunk_size = 50,
  chunk_delay_ms = 10,

  -- Icons (Nerd Font / Unicode)
  icons = {
    current = "●",
    saved = "◆",
    head = "◎",
    node = "○",
    root = "◇",
    git = "󰊢",
    symbol = "󰊕",
  },

  -- Keymaps inside the floating modal
  keymaps = {
    close = { "q", "<Esc>" },
    restore = "<CR>",
    toggle_diff_mode = "<Tab>",
    toggle_saved_only = "s",
    next_saved = "]s",
    prev_saved = "[s",
    preview_down = "<C-d>",
    preview_up = "<C-u>",
    focus_preview = "l",
    focus_tree = "h",
  },
})
```

## Commands

- `:Chronicle` / `:ChronicleToggle` — toggle the floating modal
- `:ChronicleOpen` — open the floating modal
- `:ChronicleClose` — close the floating modal

## Keymaps (inside modal)

| Key | Action |
| --- | --- |
| `j` / `k` (or `<Down>` / `<Up>`) | Move to next / previous undo node |
| `<CR>` | Restore selected undo state |
| `<Tab>` | Toggle diff mode (`vs parent` / `vs current`) |
| `s` | Toggle saved-states-only filter |
| `]s` / `[s` | Jump to next / previous saved state |
| `<C-d>` / `<C-u>` | Scroll diff preview down / up |
| `l` / `h` | Focus diff preview / graph pane |
| `q` / `<Esc>` | Close modal |

## Highlight Groups

All groups are registered with `default = true` so your colorscheme can override them cleanly:

- **Chrome:** `ChronicleNormal`, `ChronicleCursorLine`, `ChronicleCursorHidden`, `ChronicleBorder`, `ChronicleTitle`, `ChronicleFooter`, `ChronicleModeActive`, `ChronicleModeInactive`
- **Graph nodes:** `ChronicleCurrent`, `ChronicleSaved`, `ChronicleHead`, `ChronicleNode`, `ChronicleRoot`
- **Branches:** `ChronicleBranch1` .. `ChronicleBranch6`
- **Metadata:** `ChronicleSeq`, `ChronicleTime`, `ChronicleSavedBadge`, `ChronicleCurrentBadge`, `ChronicleGitBadge`, `ChronicleSymbol`, `ChronicleSnippet`, `ChronicleStatAdd`, `ChronicleStatDel`
- **Diff preview:** `ChronicleDiffAddLine`, `ChronicleDiffDelLine`, `ChronicleDiffAddInline`, `ChronicleDiffDelInline`, `ChronicleDiffAddSign`, `ChronicleDiffDelSign`, `ChronicleDiffHunk`, `ChronicleDiffLineNr`
