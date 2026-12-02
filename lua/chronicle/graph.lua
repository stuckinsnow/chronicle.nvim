local config = require("chronicle.config")
local tree_mod = require("chronicle.tree")

local M = {}

local BRANCH_HLS = {
  "ChronicleBranch1",
  "ChronicleBranch2",
  "ChronicleBranch3",
  "ChronicleBranch4",
  "ChronicleBranch5",
  "ChronicleBranch6",
}

---@param col integer
---@return string
local function branch_hl(col)
  return BRANCH_HLS[((col - 1) % #BRANCH_HLS) + 1]
end

---@param node ChronicleNode
---@param lane_col integer
---@return string, string
local function node_glyph(node, lane_col)
  local icons = config.options.icons
  if node.is_virtual_git then
    return icons.git or "󰊢", "ChronicleGitBadge"
  elseif node.is_current then
    return icons.current, "ChronicleCurrent"
  elseif node.save then
    return icons.saved, "ChronicleSaved"
  elseif node.seq == 0 then
    return icons.root, "ChronicleRoot"
  elseif node.is_head then
    return icons.head, branch_hl(lane_col)
  else
    return icons.node, branch_hl(lane_col)
  end
end

---@class GraphRenderResult
---@field lines string[]
---@field highlights { row: integer, col_start: integer, col_end: integer, hl: string }[]
---@field right_virt { row: integer, chunks: { [1]: string, [2]: string }[] }[]
---@field row_to_node table<integer, ChronicleNode>
---@field current_row integer

---Helper to append a highlighted text segment to a row builder.
---@param parts string[]
---@param hls table[]
---@param row0 integer
---@param byte_pos integer
---@param text string
---@param hl? string
---@return integer new_byte_pos
local function push_seg(parts, hls, row0, byte_pos, text, hl)
  if text == "" then
    return byte_pos
  end
  table.insert(parts, text)
  local next_pos = byte_pos + #text
  if hl then
    table.insert(hls, {
      row = row0,
      col_start = byte_pos,
      col_end = next_pos,
      hl = hl,
    })
  end
  return next_pos
end

---Append tight, dynamically aligned +added -removed diffstat to right-aligned virt_text chunks.
---@param virt { [1]: string, [2]: string }[]
---@param node ChronicleNode
---@param col_widths { add_w: integer, del_w: integer }
local function append_diffstat_virt(virt, node, col_widths)
  if config.options.diffstat_position ~= "right" then
    return
  end
  local add_w = col_widths.add_w
  local del_w = col_widths.del_w
  local total_w = (add_w > 0 and (add_w + 1) or 0) + (del_w > 0 and (del_w + 1) or 0)
  if total_w == 0 then
    return
  end
  if not node.meta_done or node.seq == 0 or (node.added == 0 and node.removed == 0) then
    table.insert(virt, { string.rep(" ", total_w), "Normal" })
    return
  end
  if add_w > 0 then
    local add_str = node.added > 0 and string.format("%" .. add_w .. "s", "+" .. node.added) or string.rep(" ", add_w)
    table.insert(virt, { add_str .. " ", node.added > 0 and "ChronicleStatAdd" or "Normal" })
  end
  if del_w > 0 then
    local del_str = node.removed > 0 and string.format("%" .. del_w .. "s", "-" .. node.removed) or string.rep(" ", del_w)
    table.insert(virt, { del_str .. " ", node.removed > 0 and "ChronicleStatDel" or "Normal" })
  end
end

---Append a fixed-width 5-block proportional diffstat bar (`▪▪▪▪▪`) to right-aligned virt_text chunks.
---@param virt { [1]: string, [2]: string }[]
---@param node ChronicleNode
local function append_diff_bar_virt(virt, node)
  if not config.options.show_diff_bar then
    return
  end
  if not node.meta_done or node.seq == 0 then
    table.insert(virt, { "      ", "Normal" })
    return
  end
  local added, removed = node.added, node.removed
  local total = added + removed
  if total == 0 then
    table.insert(virt, { "      ", "Normal" })
    return
  end
  local width = 5
  local add_blocks = math.floor((added / total) * width + 0.5)
  if added > 0 and add_blocks == 0 then
    add_blocks = 1
  end
  if removed > 0 and add_blocks == width then
    add_blocks = width - 1
  end
  local del_blocks = width - add_blocks
  if add_blocks > 0 then
    table.insert(virt, { string.rep("▪", add_blocks), "ChronicleStatAdd" })
  end
  if del_blocks > 0 then
    table.insert(virt, { string.rep("▪", del_blocks), "ChronicleStatDel" })
  end
  table.insert(virt, { " ", "Normal" })
end

---Build metadata suffix (diffstat + symbol/snippet) and right-aligned virt_text.
---@param node ChronicleNode
---@param now integer
---@param style string
---@param col_widths { add_w: integer, del_w: integer }
---@param parts string[]
---@param hls table[]
---@param row0 integer
---@param byte_pos integer
---@return integer, { [1]: string, [2]: string }[]
local function append_meta(node, now, style, col_widths, parts, hls, row0, byte_pos)
  byte_pos = push_seg(parts, hls, row0, byte_pos, " ", nil)
  local stat_right = (config.options.diffstat_position == "right")

  if node.is_virtual_git then
    byte_pos = push_seg(parts, hls, row0, byte_pos, "git HEAD", "ChronicleGitBadge")
    local virt = {}
    if style == "timeline" then
      table.insert(virt, { "HEAD  ", "ChronicleGitBadge" })
    end
    table.insert(virt, { "[git] ", "ChronicleGitBadge" })
    table.insert(virt, { string.format("%4s ", "HEAD"), "ChronicleGitBadge" })
    append_diffstat_virt(virt, node, col_widths)
    append_diff_bar_virt(virt, node)
    return byte_pos, virt
  end

  if style == "timeline" then
    -- Symbol / snippet front-and-center
    if node.seq == 0 then
      byte_pos = push_seg(parts, hls, row0, byte_pos, "initial state", "ChronicleRoot")
    elseif not node.meta_done then
      byte_pos = push_seg(parts, hls, row0, byte_pos, "…", "ChronicleSeq")
    else
      if node.symbol then
        local icon = config.options.icons.symbol
        local prefix = (icon and icon ~= "") and (icon .. " ") or ""
        byte_pos = push_seg(parts, hls, row0, byte_pos, prefix .. node.symbol, "ChronicleSymbol")
      elseif node.snippet then
        byte_pos = push_seg(parts, hls, row0, byte_pos, node.snippet, "ChronicleSnippet")
      else
        byte_pos = push_seg(parts, hls, row0, byte_pos, "edit", "ChronicleSnippet")
      end

      if not stat_right and (node.added > 0 or node.removed > 0) then
        byte_pos = push_seg(parts, hls, row0, byte_pos, "  ", nil)
        if node.added > 0 then
          byte_pos = push_seg(parts, hls, row0, byte_pos, "+" .. node.added, "ChronicleStatAdd")
        end
        if node.removed > 0 then
          if node.added > 0 then
            byte_pos = push_seg(parts, hls, row0, byte_pos, " ", nil)
          end
          byte_pos = push_seg(parts, hls, row0, byte_pos, "-" .. node.removed, "ChronicleStatDel")
        end
      end
    end

    local virt = {}
    table.insert(virt, { "#" .. node.seq .. "  ", "ChronicleSeq" })
    if node.is_git_head then
      table.insert(virt, { "[git] ", "ChronicleGitBadge" })
    end
    if node.save then
      table.insert(virt, { "[saved] ", "ChronicleSavedBadge" })
    end
    if node.is_current then
      table.insert(virt, { "[cur] ", "ChronicleCurrentBadge" })
      table.insert(virt, { string.format("%4s ", "now"), "ChronicleCurrentBadge" })
    else
      local rel = tree_mod.format_relative_time(node.time, now)
      table.insert(virt, { string.format("%4s ", rel), "ChronicleTime" })
    end
    append_diffstat_virt(virt, node, col_widths)
    append_diff_bar_virt(virt, node)
    return byte_pos, virt
  end

  -- Compact style
  if node.seq == 0 then
    byte_pos = push_seg(parts, hls, row0, byte_pos, "init  ", "ChronicleRoot")
  elseif not node.meta_done then
    byte_pos = push_seg(parts, hls, row0, byte_pos, "…  ", "ChronicleSeq")
  elseif not stat_right then
    if node.added > 0 or node.removed > 0 then
      if node.added > 0 then
        byte_pos = push_seg(parts, hls, row0, byte_pos, "+" .. node.added, "ChronicleStatAdd")
      end
      if node.removed > 0 then
        if node.added > 0 then
          byte_pos = push_seg(parts, hls, row0, byte_pos, " ", nil)
        end
        byte_pos = push_seg(parts, hls, row0, byte_pos, "-" .. node.removed, "ChronicleStatDel")
      end
      byte_pos = push_seg(parts, hls, row0, byte_pos, "  ", nil)
    else
      byte_pos = push_seg(parts, hls, row0, byte_pos, "±0  ", "ChronicleSeq")
    end
  end

  -- Treesitter symbol or trimmed line snippet
  if node.symbol then
    local icon = config.options.icons.symbol
    local prefix = (icon and icon ~= "") and (icon .. " ") or ""
    byte_pos = push_seg(parts, hls, row0, byte_pos, prefix .. node.symbol, "ChronicleSymbol")
  elseif node.snippet then
    byte_pos = push_seg(parts, hls, row0, byte_pos, node.snippet, "ChronicleSnippet")
  elseif stat_right and node.seq ~= 0 and node.meta_done then
    byte_pos = push_seg(parts, hls, row0, byte_pos, "edit", "ChronicleSnippet")
  end

  -- Right-aligned virtual text: badges -> fixed-width time -> optional far-right diffstat & diff bar
  local virt = {}
  if node.is_git_head then
    table.insert(virt, { "[git] ", "ChronicleGitBadge" })
  end
  if node.save then
    table.insert(virt, { "[saved] ", "ChronicleSavedBadge" })
  end
  if node.is_current then
    table.insert(virt, { "[cur] ", "ChronicleCurrentBadge" })
    table.insert(virt, { string.format("%4s ", "now"), "ChronicleCurrentBadge" })
  else
    local rel = tree_mod.format_relative_time(node.time, now)
    table.insert(virt, { string.format("%4s ", rel), "ChronicleTime" })
  end
  append_diffstat_virt(virt, node, col_widths)
  append_diff_bar_virt(virt, node)

  return byte_pos, virt
end

---Render the full undo graph (or saved-only filtered view).
---@param data ChronicleData
---@param opts? { saved_only?: boolean, style?: string }
---@return GraphRenderResult
function M.render(data, opts)
  opts = opts or {}
  local saved_only = opts.saved_only or false
  local style = opts.style or config.options.style or "compact"
  local is_timeline = (style == "timeline")
  local now = os.time()

  local lines = {}
  local highlights = {}
  local right_virt = {}
  local row_to_node = {}
  local current_row = 1

  -- Compute tight column widths for +added and -removed from actual nodes
  local stat_right = (config.options.diffstat_position == "right")
  local col_widths = {
    add_w = stat_right and 2 or 0,
    del_w = stat_right and 2 or 0,
  }
  for _, node in ipairs(data.ordered) do
    if node.meta_done and node.seq ~= 0 then
      if node.added > 0 then
        col_widths.add_w = math.max(col_widths.add_w, #("+" .. node.added))
      end
      if node.removed > 0 then
        col_widths.del_w = math.max(col_widths.del_w, #("-" .. node.removed))
      end
    end
  end

  if saved_only then
    local filtered = {}
    for _, node in ipairs(data.ordered) do
      if node.save or node.is_current or node.is_git_head or node.seq == 0 then
        table.insert(filtered, node)
      end
    end
    for idx, node in ipairs(filtered) do
      local row1 = #lines + 1
      local row0 = row1 - 1
      local parts = {}
      local byte_pos = 0
      byte_pos = push_seg(parts, highlights, row0, byte_pos, " ", nil)
      local glyph, ghl = node_glyph(node, 1)
      byte_pos = push_seg(parts, highlights, row0, byte_pos, glyph, ghl)
      byte_pos = push_seg(parts, highlights, row0, byte_pos, " ", nil)

      local _, virt = append_meta(node, now, style, col_widths, parts, highlights, row0, byte_pos)
      table.insert(lines, table.concat(parts))
      table.insert(right_virt, { row = row0, chunks = virt })
      row_to_node[row1] = node
      if node.is_current then
        current_row = row1
      end

      if is_timeline and idx < #filtered then
        local conn_row0 = #lines
        local cparts = {}
        local cpos = 0
        cpos = push_seg(cparts, highlights, conn_row0, cpos, " ", nil)
        push_seg(cparts, highlights, conn_row0, cpos, "│", branch_hl(1))
        table.insert(lines, table.concat(cparts))
      end
    end
    return {
      lines = lines,
      highlights = highlights,
      right_virt = right_virt,
      row_to_node = row_to_node,
      current_row = current_row,
    }
  end

  -- Full git-graph style lane assignment (newest at top, oldest at bottom)
  -- `lanes[col]` holds the target `seq` that lane `col` is currently traveling toward.
  ---@type (integer|false)[]
  local lanes = {}

  local function trim_lanes()
    while #lanes > 0 and not lanes[#lanes] do
      table.remove(lanes)
    end
  end

  local function first_free_lane()
    for i = 1, #lanes do
      if not lanes[i] then
        return i
      end
    end
    return #lanes + 1
  end

  for idx, node in ipairs(data.ordered) do
    local row1 = #lines + 1
    local row0 = row1 - 1
    -- Find all lanes arriving at `node.seq`
    local matches = {}
    for col = 1, #lanes do
      if lanes[col] == node.seq then
        table.insert(matches, col)
      end
    end

    local node_col
    if #matches == 0 then
      node_col = first_free_lane()
      lanes[node_col] = node.seq
    else
      node_col = matches[1]
    end

    local max_merge_col = (#matches > 1) and matches[#matches] or node_col
    local merge_set = {}
    for m = 2, #matches do
      merge_set[matches[m]] = true
    end

    local parts = {}
    local byte_pos = 0
    byte_pos = push_seg(parts, highlights, row0, byte_pos, " ", nil)

    local total_cols = math.max(#lanes, node_col)
    for col = 1, total_cols do
      local is_merging = merge_set[col] == true
      local between_merge = (col > node_col and col < max_merge_col)

      if col == node_col then
        local glyph, ghl = node_glyph(node, col)
        byte_pos = push_seg(parts, highlights, row0, byte_pos, glyph, ghl)
        if max_merge_col > node_col then
          byte_pos = push_seg(parts, highlights, row0, byte_pos, "─", branch_hl(max_merge_col))
        else
          byte_pos = push_seg(parts, highlights, row0, byte_pos, " ", nil)
        end
      elseif is_merging then
        local curve = (col == max_merge_col) and "╯" or "┴"
        byte_pos = push_seg(parts, highlights, row0, byte_pos, curve, branch_hl(col))
        if col < max_merge_col then
          byte_pos = push_seg(parts, highlights, row0, byte_pos, "─", branch_hl(max_merge_col))
        else
          byte_pos = push_seg(parts, highlights, row0, byte_pos, " ", nil)
        end
      elseif between_merge then
        if lanes[col] then
          byte_pos = push_seg(parts, highlights, row0, byte_pos, "│", branch_hl(col))
        else
          byte_pos = push_seg(parts, highlights, row0, byte_pos, "─", branch_hl(max_merge_col))
        end
        byte_pos = push_seg(parts, highlights, row0, byte_pos, "─", branch_hl(max_merge_col))
      else
        if lanes[col] then
          byte_pos = push_seg(parts, highlights, row0, byte_pos, "│", branch_hl(col))
        else
          byte_pos = push_seg(parts, highlights, row0, byte_pos, " ", nil)
        end
        byte_pos = push_seg(parts, highlights, row0, byte_pos, " ", nil)
      end
    end

    local _, virt = append_meta(node, now, style, col_widths, parts, highlights, row0, byte_pos)
    table.insert(lines, table.concat(parts))
    table.insert(right_virt, { row = row0, chunks = virt })
    row_to_node[row1] = node
    if node.is_current then
      current_row = row1
    end

    -- Advance lanes for the next row
    for m = 2, #matches do
      lanes[matches[m]] = false
    end
    if node.parent ~= nil then
      lanes[node_col] = node.parent
    else
      lanes[node_col] = false
    end
    trim_lanes()

    -- In timeline style, insert an airy rail connector row between nodes
    if is_timeline and idx < #data.ordered and #lanes > 0 then
      local conn_row0 = #lines
      local cparts = {}
      local cpos = 0
      cpos = push_seg(cparts, highlights, conn_row0, cpos, " ", nil)
      for col = 1, #lanes do
        if lanes[col] then
          cpos = push_seg(cparts, highlights, conn_row0, cpos, "│", branch_hl(col))
        else
          cpos = push_seg(cparts, highlights, conn_row0, cpos, " ", nil)
        end
        cpos = push_seg(cparts, highlights, conn_row0, cpos, " ", nil)
      end
      table.insert(lines, table.concat(cparts))
    end
  end

  return {
    lines = lines,
    highlights = highlights,
    right_virt = right_virt,
    row_to_node = row_to_node,
    current_row = current_row,
  }
end

return M
