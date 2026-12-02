local M = {}

M.defaults = {
  -- Visual style: "compact" (dense 1-line rows) or "timeline" (airy rails)
  style = "compact",
  -- Show proportional 5-block green/red diff bar on the far right
  show_diff_bar = true,
  -- Position of +added -removed diffstat: "left" or "right"
  diffstat_position = "left",
  -- Tag matching undo state with [git] (or pin git HEAD at bottom if outside undo history)
  show_git_head = true,

  -- Layout dimensions (fraction of Neovim editor size)
  width = 0.86,
  height = 0.80,
  tree_width_ratio = 0.40,
  border = "rounded",

  -- Initial diff mode: "parent" (delta of this edit) or "current" (delta vs current buffer)
  diff_mode = "parent",
  -- Lines of surrounding context in diff preview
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
}

M.options = vim.deepcopy(M.defaults)

---@param opts? table
function M.setup(opts)
  M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
  M.setup_highlights()
end

function M.setup_highlights()
  local set = function(name, val)
    val.default = true
    vim.api.nvim_set_hl(0, name, val)
  end

  -- Node & rail highlights
  set("ChronicleCurrent", { link = "DiagnosticInfo" })
  set("ChronicleSaved", { link = "DiagnosticOk" })
  set("ChronicleHead", { link = "Special" })
  set("ChronicleNode", { link = "Comment" })
  set("ChronicleRoot", { link = "NonText" })

  -- Color-coded branch lanes
  set("ChronicleBranch1", { link = "DiagnosticInfo" })
  set("ChronicleBranch2", { link = "DiagnosticHint" })
  set("ChronicleBranch3", { link = "String" })
  set("ChronicleBranch4", { link = "Special" })
  set("ChronicleBranch5", { link = "DiagnosticWarn" })
  set("ChronicleBranch6", { link = "Function" })

  -- Metadata highlights
  set("ChronicleSeq", { link = "Comment" })
  set("ChronicleTime", { link = "Comment" })
  set("ChronicleSavedBadge", { link = "DiagnosticOk" })
  set("ChronicleCurrentBadge", { link = "DiagnosticInfo" })
  set("ChronicleGitBadge", { link = "DiagnosticWarn" })
  set("ChronicleSymbol", { link = "Function" })
  set("ChronicleSnippet", { link = "Comment" })
  set("ChronicleStatAdd", { link = "DiffAdd" })
  set("ChronicleStatDel", { link = "DiffDelete" })

  -- Diff preview highlights (subtle line backgrounds + crisp inline word highlights)
  local diff_add = vim.api.nvim_get_hl(0, { name = "DiffAdd", link = false })
  local diff_del = vim.api.nvim_get_hl(0, { name = "DiffDelete", link = false })
  local diff_text = vim.api.nvim_get_hl(0, { name = "DiffText", link = false })

  set("ChronicleDiffAddLine", { bg = diff_add.bg or "#1f3328" })
  set("ChronicleDiffDelLine", { bg = diff_del.bg or "#3b2025" })
  set("ChronicleDiffAddInline", { bg = diff_text.bg or "#2d5a3f", bold = true })
  set("ChronicleDiffDelInline", { bg = diff_del.fg and "#6b2934" or "#5c2630", bold = true })
  set("ChronicleDiffAddSign", { fg = diff_add.fg or "#a6e3a1", bold = true })
  set("ChronicleDiffDelSign", { fg = diff_del.fg or "#f38ba8", bold = true })
  set("ChronicleDiffHunk", { link = "Title" })
  set("ChronicleDiffLineNr", { link = "LineNr" })

  -- Window chrome
  set("ChronicleNormal", { link = "NormalFloat" })
  set("ChronicleCursorLine", { link = "CursorLine" })
  set("ChronicleCursorHidden", { blend = 100, nocombine = true })
  set("ChronicleBorder", { link = "FloatBorder" })
  set("ChronicleTitle", { link = "FloatTitle" })
  set("ChronicleFooter", { link = "Comment" })
  set("ChronicleModeActive", { link = "Visual" })
  set("ChronicleModeInactive", { link = "Comment" })
end

return M
