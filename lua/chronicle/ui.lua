local config = require("chronicle.config")
local diff_mod = require("chronicle.diff")
local graph_mod = require("chronicle.graph")
local tree_mod = require("chronicle.tree")

local M = {}

local NS_TREE = vim.api.nvim_create_namespace("chronicle_graph")
local NS_DIFF = vim.api.nvim_create_namespace("chronicle_diff")

---@class ChronicleUIState
---@field target_buf integer
---@field target_win integer
---@field tree_buf integer
---@field preview_buf integer
---@field tree_win integer
---@field preview_win integer
---@field data ChronicleData
---@field graph GraphRenderResult
---@field diff_mode "parent"|"current"
---@field saved_only boolean
---@field aug integer
---@field cancel_meta fun()?
---@field clear_progress_timer uv_timer_t?
---@field meta_progress string?
---@field saved_guicursor string?

---@type ChronicleUIState?
local state = nil

local BORDER_PRESETS = {
  bold = { "┏", "━", "┓", "┃", "┛", "━", "┗", "┃" },
  padded = { " ", " ", " ", " ", " ", " ", " ", " " },
}

---@param border string|table?
---@return string|table
local function resolve_border(border)
  if type(border) == "string" and BORDER_PRESETS[border] then
    return BORDER_PRESETS[border]
  end
  return border or "rounded"
end

---Compute centered two-pane floating window geometry.
---@return table tree_cfg, table preview_cfg
local function calc_layout()
  local opts = config.options
  local border = resolve_border(opts.border)
  local cols = vim.o.columns
  local lines = vim.o.lines - vim.o.cmdheight - 1

  local total_w = math.max(60, math.floor(cols * (opts.width or 0.86)))
  local total_h = math.max(14, math.floor(lines * (opts.height or 0.80)))

  local start_col = math.max(0, math.floor((cols - total_w) / 2))
  local start_row = math.max(0, math.floor((lines - total_h) / 2))

  -- Gap of 1 column between the two bordered panes (each border adds 2 cols)
  local gap = 1
  local inner_total = total_w - 4 - gap
  local tree_w = math.max(26, math.floor(inner_total * (opts.tree_width_ratio or 0.40)))
  local preview_w = math.max(26, inner_total - tree_w)
  local win_h = math.max(10, total_h - 2)

  local tree_cfg = {
    relative = "editor",
    row = start_row,
    col = start_col,
    width = tree_w,
    height = win_h,
    style = "minimal",
    border = border,
    title = " Chronicle ",
    title_pos = "left",
    footer = "",
    footer_pos = "center",
    zindex = 50,
  }

  local preview_cfg = {
    relative = "editor",
    row = start_row,
    col = start_col + tree_w + 2 + gap,
    width = preview_w,
    height = win_h,
    style = "minimal",
    border = border,
    title = " Diff ",
    title_pos = "left",
    footer = "",
    footer_pos = "right",
    zindex = 50,
  }

  return tree_cfg, preview_cfg
end

---@return ChronicleNode?
local function current_selected_node()
  if not state or not vim.api.nvim_win_is_valid(state.tree_win) then
    return nil
  end
  local row = vim.api.nvim_win_get_cursor(state.tree_win)[1]
  return state.graph.row_to_node[row]
end

local function update_tree_chrome()
  if not state or not vim.api.nvim_win_is_valid(state.tree_win) then
    return
  end
  local name = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(state.target_buf), ":t")
  if name == "" then
    name = "[No Name]"
  end
  local filter_tag = state.saved_only and " [saved]" or ""
  local prog_tag = state.meta_progress and (" " .. state.meta_progress) or ""
  local title = string.format(
    " Chronicle · %s (%d states · %d %s)%s%s ",
    name,
    #state.data.ordered,
    state.data.branch_count,
    state.data.branch_count == 1 and "branch" or "branches",
    filter_tag,
    prog_tag
  )
  local footer = " <CR> restore · Tab diff · s saved · ]s/[s jump · q close "
  vim.api.nvim_win_set_config(state.tree_win, {
    title = { { title, "ChronicleTitle" } },
    title_pos = "left",
    footer = { { footer, "ChronicleFooter" } },
    footer_pos = "center",
  })
end

local function update_preview()
  if not state or not vim.api.nvim_buf_is_valid(state.preview_buf) then
    return
  end
  local node = current_selected_node()
  if not node then
    return
  end

  local old_lines, new_lines, label
  if node.is_virtual_git then
    local cur_node = state.data.nodes[state.data.seq_cur]
    old_lines = node.lines or {}
    new_lines = (cur_node and cur_node.lines) or {}
    label = " Diff: git HEAD → Current "
  elseif state.diff_mode == "current" then
    local cur_node = state.data.nodes[state.data.seq_cur]
    old_lines = (cur_node and cur_node.lines) or {}
    new_lines = node.lines or {}
    label = string.format(" Diff vs Current (seq #%d) ", node.seq)
  else
    local parent_node = node.parent and state.data.nodes[node.parent] or nil
    old_lines = (parent_node and parent_node.lines) or {}
    new_lines = node.lines or {}
    label = string.format(" Diff vs Parent (seq #%d) ", node.seq)
  end

  local added, removed = diff_mod.render(
    state.preview_buf,
    NS_DIFF,
    old_lines,
    new_lines,
    state.data.lang
  )

  if vim.api.nvim_win_is_valid(state.preview_win) then
    local title_chunks = { { label, "ChronicleTitle" } }
    if added > 0 then
      table.insert(title_chunks, { "+" .. added .. " ", "ChronicleStatAdd" })
    end
    if removed > 0 then
      table.insert(title_chunks, { "-" .. removed .. " ", "ChronicleStatDel" })
    end
    local is_parent = state.diff_mode == "parent"
    local footer_chunks = {
      { " Tab: ", "ChronicleFooter" },
      { " vs parent ", is_parent and "ChronicleModeActive" or "ChronicleModeInactive" },
      { " ", "ChronicleFooter" },
      { " vs current ", is_parent and "ChronicleModeInactive" or "ChronicleModeActive" },
      { " ", "ChronicleFooter" },
    }
    vim.api.nvim_win_set_config(state.preview_win, {
      title = title_chunks,
      title_pos = "left",
      footer = footer_chunks,
      footer_pos = "right",
    })
    -- Reset preview scroll to top when switching nodes
    vim.api.nvim_win_set_cursor(state.preview_win, { 1, 0 })
  end
end

---@param preserve_cursor? boolean
local function render_tree_buf(preserve_cursor)
  if not state or not vim.api.nvim_buf_is_valid(state.tree_buf) then
    return
  end
  local prev_row
  if preserve_cursor and vim.api.nvim_win_is_valid(state.tree_win) then
    prev_row = vim.api.nvim_win_get_cursor(state.tree_win)[1]
  end

  state.graph = graph_mod.render(state.data, {
    saved_only = state.saved_only,
    style = config.options.style,
  })

  vim.bo[state.tree_buf].modifiable = true
  vim.api.nvim_buf_clear_namespace(state.tree_buf, NS_TREE, 0, -1)
  vim.api.nvim_buf_set_lines(state.tree_buf, 0, -1, false, state.graph.lines)

  for _, hl in ipairs(state.graph.highlights) do
    pcall(vim.api.nvim_buf_set_extmark, state.tree_buf, NS_TREE, hl.row, hl.col_start, {
      end_col = hl.col_end,
      hl_group = hl.hl,
      priority = 120,
    })
  end

  for _, rv in ipairs(state.graph.right_virt) do
    pcall(vim.api.nvim_buf_set_extmark, state.tree_buf, NS_TREE, rv.row, 0, {
      virt_text = rv.chunks,
      virt_text_pos = "right_align",
      priority = 110,
    })
  end

  vim.bo[state.tree_buf].modifiable = false

  if vim.api.nvim_win_is_valid(state.tree_win) then
    local desired = prev_row or state.graph.current_row
    local target_row = math.max(1, math.min(desired, math.max(1, #state.graph.lines)))
    vim.api.nvim_win_set_cursor(state.tree_win, { target_row, 0 })
  end
  update_tree_chrome()
  if not preserve_cursor then
    update_preview()
  end
end

---@param dir 1|-1
local function step_node(dir)
  if not state or not vim.api.nvim_win_is_valid(state.tree_win) then
    return
  end
  local cur_row = vim.api.nvim_win_get_cursor(state.tree_win)[1]
  local total = #state.graph.lines
  local r = cur_row + dir
  while r >= 1 and r <= total do
    if state.graph.row_to_node[r] then
      vim.api.nvim_win_set_cursor(state.tree_win, { r, 0 })
      update_preview()
      return
    end
    r = r + dir
  end
end

---@param dir 1|-1
local function jump_saved(dir)
  if not state or not vim.api.nvim_win_is_valid(state.tree_win) then
    return
  end
  local cur_row = vim.api.nvim_win_get_cursor(state.tree_win)[1]
  local total = #state.graph.lines
  local r = cur_row + dir
  while r >= 1 and r <= total do
    local node = state.graph.row_to_node[r]
    if node and node.save then
      vim.api.nvim_win_set_cursor(state.tree_win, { r, 0 })
      update_preview()
      return
    end
    r = r + dir
  end
end

---@param delta integer
local function scroll_preview(delta)
  if not state or not vim.api.nvim_win_is_valid(state.preview_win) then
    return
  end
  vim.api.nvim_win_call(state.preview_win, function()
    local cur = vim.api.nvim_win_get_cursor(0)[1]
    local total = vim.api.nvim_buf_line_count(state.preview_buf)
    local target = math.max(1, math.min(total, cur + delta))
    vim.api.nvim_win_set_cursor(0, { target, 0 })
    vim.cmd("normal! zz")
  end)
end

local function hide_cursor()
  if not state then
    return
  end
  if not state.saved_guicursor then
    state.saved_guicursor = vim.o.guicursor
  end
  vim.opt.guicursor:append("a:ChronicleCursorHidden")
end

local function restore_cursor(s)
  local target = s or state
  if target and target.saved_guicursor then
    vim.o.guicursor = target.saved_guicursor
    target.saved_guicursor = nil
  end
end

function M.close()
  if not state then
    return
  end
  local s = state
  state = nil

  restore_cursor(s)
  if s.cancel_meta then
    pcall(s.cancel_meta)
  end
  if s.clear_progress_timer and not s.clear_progress_timer:is_closing() then
    pcall(s.clear_progress_timer.stop, s.clear_progress_timer)
    pcall(s.clear_progress_timer.close, s.clear_progress_timer)
  end
  pcall(vim.api.nvim_del_augroup_by_id, s.aug)
  if vim.api.nvim_win_is_valid(s.tree_win) then
    pcall(vim.api.nvim_win_close, s.tree_win, true)
  end
  if vim.api.nvim_win_is_valid(s.preview_win) then
    pcall(vim.api.nvim_win_close, s.preview_win, true)
  end
  if vim.api.nvim_buf_is_valid(s.tree_buf) then
    pcall(vim.api.nvim_buf_delete, s.tree_buf, { force = true })
  end
  if vim.api.nvim_buf_is_valid(s.preview_buf) then
    pcall(vim.api.nvim_buf_delete, s.preview_buf, { force = true })
  end
  if vim.api.nvim_win_is_valid(s.target_win) then
    pcall(vim.api.nvim_set_current_win, s.target_win)
  end
end

local function restore_selected()
  if not state then
    return
  end
  local node = current_selected_node()
  local target_buf = state.target_buf
  local target_win = state.target_win
  M.close()

  if not node or not vim.api.nvim_buf_is_valid(target_buf) then
    return
  end

  if vim.api.nvim_win_is_valid(target_win) then
    vim.api.nvim_set_current_win(target_win)
  end

  vim.api.nvim_buf_call(target_buf, function()
    if node.is_virtual_git and node.lines then
      vim.api.nvim_buf_set_lines(target_buf, 0, -1, false, node.lines)
    elseif node.seq == 0 then
      vim.cmd("silent! undo 0")
    else
      vim.cmd("silent! undo " .. node.seq)
    end
  end)
end

---@param buf integer
---@param keys string|string[]
---@param fn function
local function map_keys(buf, keys, fn)
  if type(keys) == "string" then
    keys = { keys }
  end
  for _, k in ipairs(keys) do
    vim.keymap.set("n", k, fn, { buffer = buf, nowait = true, silent = true })
  end
end

local function attach_keymaps()
  if not state then
    return
  end
  local km = config.options.keymaps
  local tbuf = state.tree_buf
  local pbuf = state.preview_buf

  -- Close from either pane
  map_keys(tbuf, km.close, M.close)
  map_keys(pbuf, km.close, M.close)

  -- Restore from either pane
  map_keys(tbuf, km.restore, restore_selected)
  map_keys(pbuf, km.restore, restore_selected)

  -- Toggle diff mode
  local toggle_diff = function()
    if not state then
      return
    end
    state.diff_mode = (state.diff_mode == "parent") and "current" or "parent"
    update_preview()
  end
  map_keys(tbuf, km.toggle_diff_mode, toggle_diff)
  map_keys(pbuf, km.toggle_diff_mode, toggle_diff)

  -- Smart node-to-node stepping (skips connector rows in timeline style)
  map_keys(tbuf, { "j", "<Down>" }, function()
    step_node(1)
  end)
  map_keys(tbuf, { "k", "<Up>" }, function()
    step_node(-1)
  end)

  -- Saved-only filter & jump
  map_keys(tbuf, km.toggle_saved_only, function()
    if not state then
      return
    end
    state.saved_only = not state.saved_only
    render_tree_buf()
  end)
  map_keys(tbuf, km.next_saved, function()
    jump_saved(1)
  end)
  map_keys(tbuf, km.prev_saved, function()
    jump_saved(-1)
  end)

  -- Preview scrolling from graph pane
  map_keys(tbuf, km.preview_down, function()
    scroll_preview(10)
  end)
  map_keys(tbuf, km.preview_up, function()
    scroll_preview(-10)
  end)

  -- Pane focus switching
  map_keys(tbuf, km.focus_preview, function()
    if state and vim.api.nvim_win_is_valid(state.preview_win) then
      vim.api.nvim_set_current_win(state.preview_win)
    end
  end)
  map_keys(pbuf, km.focus_tree, function()
    if state and vim.api.nvim_win_is_valid(state.tree_win) then
      vim.api.nvim_set_current_win(state.tree_win)
    end
  end)
end

function M.is_open()
  return state ~= nil and vim.api.nvim_win_is_valid(state.tree_win)
end

function M.open()
  if M.is_open() then
    M.close()
    return
  end

  local target_buf = vim.api.nvim_get_current_buf()
  local target_win = vim.api.nvim_get_current_win()

  local data, err = tree_mod.collect(target_buf, target_win)
  if not data then
    vim.notify("chronicle.nvim: " .. (err or "unable to open"), vim.log.levels.WARN)
    return
  end

  local tree_buf = vim.api.nvim_create_buf(false, true)
  local preview_buf = vim.api.nvim_create_buf(false, true)

  for _, b in ipairs({ tree_buf, preview_buf }) do
    vim.bo[b].buftype = "nofile"
    vim.bo[b].bufhidden = "wipe"
    vim.bo[b].swapfile = false
    vim.bo[b].modifiable = false
  end
  vim.bo[tree_buf].filetype = "chronicle"
  vim.bo[preview_buf].filetype = "chronicle_diff"

  local tree_cfg, preview_cfg = calc_layout()
  local preview_win = vim.api.nvim_open_win(preview_buf, false, preview_cfg)
  local tree_win = vim.api.nvim_open_win(tree_buf, true, tree_cfg)

  local winhl =
    "Normal:ChronicleNormal,CursorLine:ChronicleCursorLine,FloatBorder:ChronicleBorder,FloatTitle:ChronicleTitle,FloatFooter:ChronicleFooter"
  vim.wo[tree_win].winhighlight = winhl
  vim.wo[tree_win].cursorline = true
  vim.wo[tree_win].wrap = false
  vim.wo[tree_win].number = false
  vim.wo[tree_win].relativenumber = false
  vim.wo[tree_win].signcolumn = "no"

  vim.wo[preview_win].winhighlight = winhl
  vim.wo[preview_win].cursorline = false
  vim.wo[preview_win].wrap = false
  vim.wo[preview_win].number = false
  vim.wo[preview_win].relativenumber = false
  vim.wo[preview_win].signcolumn = "no"

  local aug = vim.api.nvim_create_augroup("ChronicleModal", { clear = true })

  state = {
    target_buf = target_buf,
    target_win = target_win,
    tree_buf = tree_buf,
    preview_buf = preview_buf,
    tree_win = tree_win,
    preview_win = preview_win,
    data = data,
    graph = { lines = {}, highlights = {}, right_virt = {}, row_to_node = {}, current_row = 1 },
    diff_mode = config.options.diff_mode or "parent",
    saved_only = false,
    aug = aug,
    cancel_meta = nil,
    clear_progress_timer = nil,
    meta_progress = nil,
    saved_guicursor = nil,
  }

  hide_cursor()
  attach_keymaps()

  -- Synchronously enrich the initially visible rows so frame 0 has exact column widths & zero layout shift
  local initial_batch = math.min(#data.ordered, tree_cfg.height, config.options.chunk_size or 50)
  for i = 1, initial_batch do
    local node = data.ordered[i]
    if not node.meta_done then
      local parent_node = node.parent and data.nodes[node.parent] or nil
      tree_mod.compute_node_meta(node, parent_node, data.lang)
    end
  end

  render_tree_buf(false)

  -- Enrich remaining nodes asynchronously in chunks
  if initial_batch < #data.ordered then
    state.cancel_meta = tree_mod.compute_meta_async(data, {
      chunk_size = config.options.chunk_size,
      delay_ms = config.options.chunk_delay_ms,
      on_chunk = function(done, total)
        if not state or state.data ~= data then
          return
        end
        state.meta_progress = string.format("[%d/%d]", done, total)
        render_tree_buf(true)
      end,
      on_done = function()
        if not state or state.data ~= data then
          return
        end
        local total = #data.ordered
        state.meta_progress = string.format("[%d/%d]", total, total)
        state.cancel_meta = nil
        update_tree_chrome()

        local t = (vim.uv or vim.loop).new_timer()
        state.clear_progress_timer = t
        t:start(
          1000,
          0,
          vim.schedule_wrap(function()
            if not t:is_closing() then
              t:stop()
              t:close()
            end
            if not state or state.data ~= data then
              return
            end
            state.clear_progress_timer = nil
            state.meta_progress = nil
            update_tree_chrome()
          end)
        )
      end,
    })
  end

  vim.api.nvim_create_autocmd("CursorMoved", {
    group = aug,
    buffer = tree_buf,
    callback = function()
      update_preview()
    end,
  })

  vim.api.nvim_create_autocmd("BufEnter", {
    group = aug,
    buffer = tree_buf,
    callback = function()
      hide_cursor()
    end,
  })

  vim.api.nvim_create_autocmd("BufLeave", {
    group = aug,
    buffer = tree_buf,
    callback = function()
      restore_cursor()
    end,
  })

  vim.api.nvim_create_autocmd("WinClosed", {
    group = aug,
    callback = function(ev)
      if not state then
        return
      end
      local closed = tonumber(ev.match)
      if closed == state.tree_win or closed == state.preview_win then
        vim.schedule(M.close)
      end
    end,
  })

  vim.api.nvim_create_autocmd("VimResized", {
    group = aug,
    callback = function()
      if not state then
        return
      end
      local tc, pc = calc_layout()
      if vim.api.nvim_win_is_valid(state.tree_win) then
        vim.api.nvim_win_set_config(state.tree_win, tc)
      end
      if vim.api.nvim_win_is_valid(state.preview_win) then
        vim.api.nvim_win_set_config(state.preview_win, pc)
      end
    end,
  })
end

function M.toggle()
  if M.is_open() then
    M.close()
  else
    M.open()
  end
end

return M
