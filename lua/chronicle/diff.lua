local config = require("chronicle.config")

local M = {}

---Tokenize a line into words, whitespace runs, and single punctuation chars with byte offsets.
---@param line string
---@return string[] tokens
---@return { [1]: integer, [2]: integer }[] spans -- 0-indexed [start_col, end_col)
local function tokenize(line)
  local tokens = {}
  local spans = {}
  local i = 1
  local len = #line
  while i <= len do
    local s, e = line:find("^[%w_]+", i)
    if not s then
      s, e = line:find("^%s+", i)
    end
    if not s then
      s, e = i, i
    end
    table.insert(tokens, line:sub(s, e))
    table.insert(spans, { s - 1, e })
    i = e + 1
  end
  return tokens, spans
end

---Compute inline changed byte spans between an old line and a new line.
---@param old_line string
---@param new_line string
---@return { [1]: integer, [2]: integer }[] old_spans
---@return { [1]: integer, [2]: integer }[] new_spans
local function inline_diff_spans(old_line, new_line)
  if old_line == new_line or #old_line > 500 or #new_line > 500 then
    return {}, {}
  end
  local old_toks, old_sp = tokenize(old_line)
  local new_toks, new_sp = tokenize(new_line)
  if #old_toks == 0 or #new_toks == 0 then
    return {}, {}
  end

  local hunks = vim.diff(table.concat(old_toks, "\n") .. "\n", table.concat(new_toks, "\n") .. "\n", {
    result_type = "indices",
    algorithm = "histogram",
  })

  local old_ranges = {}
  local new_ranges = {}
  for _, h in ipairs(hunks) do
    local sa, ca, sb, cb = h[1], h[2], h[3], h[4]
    if ca > 0 and old_sp[sa] and old_sp[sa + ca - 1] then
      table.insert(old_ranges, { old_sp[sa][1], old_sp[sa + ca - 1][2] })
    end
    if cb > 0 and new_sp[sb] and new_sp[sb + cb - 1] then
      table.insert(new_ranges, { new_sp[sb][1], new_sp[sb + cb - 1][2] })
    end
  end
  return old_ranges, new_ranges
end

---Render a Delta-style diff into `preview_buf`.
---@param preview_buf integer
---@param ns_id integer
---@param old_lines string[]
---@param new_lines string[]
---@param lang string?
---@return integer added
---@return integer removed
function M.render(preview_buf, ns_id, old_lines, new_lines, lang)
  vim.api.nvim_buf_clear_namespace(preview_buf, ns_id, 0, -1)
  pcall(vim.treesitter.stop, preview_buf)

  local old_text = table.concat(old_lines or {}, "\n")
  local new_text = table.concat(new_lines or {}, "\n")
  if old_text ~= "" then
    old_text = old_text .. "\n"
  end
  if new_text ~= "" then
    new_text = new_text .. "\n"
  end

  vim.bo[preview_buf].modifiable = true

  if old_text == new_text then
    vim.api.nvim_buf_set_lines(preview_buf, 0, -1, false, { "", "  No differences for this state." })
    vim.api.nvim_buf_set_extmark(preview_buf, ns_id, 1, 0, {
      line_hl_group = "Comment",
    })
    vim.bo[preview_buf].modifiable = false
    return 0, 0
  end

  local hunks = vim.diff(old_text, new_text, {
    result_type = "indices",
    algorithm = "histogram",
  })

  if #hunks == 0 then
    vim.api.nvim_buf_set_lines(preview_buf, 0, -1, false, { "", "  No differences for this state." })
    vim.bo[preview_buf].modifiable = false
    return 0, 0
  end

  local ctx = config.options.diff_context or 3
  local total_added = 0
  local total_removed = 0

  -- Group nearby hunks whose context overlaps
  local groups = {}
  for _, h in ipairs(hunks) do
    total_removed = total_removed + h[2]
    total_added = total_added + h[4]

    local start_a = h[2] > 0 and h[1] or math.max(1, h[1] + 1)
    local end_a = h[2] > 0 and (h[1] + h[2] - 1) or h[1]
    local ctx_start_a = math.max(1, start_a - ctx)
    local ctx_end_a = math.min(#old_lines, end_a + ctx)

    local prev = groups[#groups]
    if prev and ctx_start_a <= prev.ctx_end_a + 1 then
      prev.ctx_end_a = math.max(prev.ctx_end_a, ctx_end_a)
      table.insert(prev.hunks, h)
    else
      table.insert(groups, {
        ctx_start_a = ctx_start_a,
        ctx_end_a = ctx_end_a,
        hunks = { h },
      })
    end
  end

  local out_lines = {}
  ---@type { kind: "ctx"|"del"|"add", lnum_a: integer?, lnum_b: integer?, header: string?, inline: { [1]: integer, [2]: integer }[]? }[]
  local row_meta = {}

  for g_idx, group in ipairs(groups) do
    local first_h = group.hunks[1]
    local last_h = group.hunks[#group.hunks]
    local a_from = group.ctx_start_a
    local a_to = group.ctx_end_a
    local b_offset = (first_h[4] > 0 and first_h[3] or (first_h[3] + 1))
      - (first_h[2] > 0 and first_h[1] or (first_h[1] + 1))
    local b_from = math.max(1, a_from + b_offset)
    local b_count = (a_to - a_from + 1)
    for _, h in ipairs(group.hunks) do
      b_count = b_count + (h[4] - h[2])
    end
    local header = string.format(
      "── @@ -%d,%d +%d,%d @@ %s",
      a_from,
      math.max(0, a_to - a_from + 1),
      b_from,
      math.max(0, b_count),
      string.rep("─", 32)
    )

    local cur_a = a_from
    local cur_b = b_from
    local first_row_in_group = true

    local function push_row(text, meta)
      if first_row_in_group then
        meta.header = header
        meta.is_first_group = (g_idx == 1)
        first_row_in_group = false
      end
      table.insert(out_lines, text)
      table.insert(row_meta, meta)
    end

    for _, h in ipairs(group.hunks) do
      local sa, ca, sb, cb = h[1], h[2], h[3], h[4]
      local hunk_a_start = ca > 0 and sa or (sa + 1)

      -- Leading context lines before this hunk
      while cur_a < hunk_a_start and cur_a <= #old_lines do
        push_row(old_lines[cur_a] or "", {
          kind = "ctx",
          lnum_a = cur_a,
          lnum_b = cur_b,
        })
        cur_a = cur_a + 1
        cur_b = cur_b + 1
      end

      -- Collect deleted and added lines for paired inline diffs
      local del_rows = {}
      local add_rows = {}
      for i = 0, ca - 1 do
        local ln = sa + i
        table.insert(del_rows, { lnum = ln, text = old_lines[ln] or "" })
      end
      for i = 0, cb - 1 do
        local ln = sb + i
        table.insert(add_rows, { lnum = ln, text = new_lines[ln] or "" })
      end

      local pair_count = math.min(#del_rows, #add_rows, 20)
      local del_inline = {}
      local add_inline = {}
      for i = 1, pair_count do
        local o_sp, n_sp = inline_diff_spans(del_rows[i].text, add_rows[i].text)
        del_inline[i] = o_sp
        add_inline[i] = n_sp
      end

      for i, d in ipairs(del_rows) do
        push_row(d.text, {
          kind = "del",
          lnum_a = d.lnum,
          inline = del_inline[i],
        })
      end
      for i, a in ipairs(add_rows) do
        push_row(a.text, {
          kind = "add",
          lnum_b = a.lnum,
          inline = add_inline[i],
        })
      end

      cur_a = hunk_a_start + ca
      cur_b = (cb > 0 and sb or (sb + 1)) + cb
    end

    -- Trailing context lines after last hunk in group
    while cur_a <= a_to and cur_a <= #old_lines do
      push_row(old_lines[cur_a] or "", {
        kind = "ctx",
        lnum_a = cur_a,
        lnum_b = cur_b,
      })
      cur_a = cur_a + 1
      cur_b = cur_b + 1
    end
  end

  vim.api.nvim_buf_set_lines(preview_buf, 0, -1, false, out_lines)

  -- Enable Treesitter syntax highlighting on the clean code lines
  if lang and lang ~= "" then
    pcall(vim.treesitter.start, preview_buf, lang)
  end

  -- Apply gutter extmarks, hunk headers, line backgrounds, and word-level highlights
  for i, meta in ipairs(row_meta) do
    local row0 = i - 1

    if meta.header then
      local vlines = {}
      if not meta.is_first_group then
        table.insert(vlines, { { "", "Normal" } })
      end
      table.insert(vlines, { { " " .. meta.header, "ChronicleDiffHunk" } })
      vim.api.nvim_buf_set_extmark(preview_buf, ns_id, row0, 0, {
        virt_lines = vlines,
        virt_lines_above = true,
      })
    end

    local lnum_str = string.format("%4s", tostring(meta.lnum_b or meta.lnum_a or ""))
    if meta.kind == "add" then
      vim.api.nvim_buf_set_extmark(preview_buf, ns_id, row0, 0, {
        virt_text = {
          { lnum_str .. " ", "ChronicleDiffLineNr" },
          { "+ ", "ChronicleDiffAddSign" },
        },
        virt_text_pos = "inline",
        line_hl_group = "ChronicleDiffAddLine",
        priority = 90,
      })
      if meta.inline then
        for _, sp in ipairs(meta.inline) do
          pcall(vim.api.nvim_buf_set_extmark, preview_buf, ns_id, row0, sp[1], {
            end_col = sp[2],
            hl_group = "ChronicleDiffAddInline",
            priority = 200,
          })
        end
      end
    elseif meta.kind == "del" then
      vim.api.nvim_buf_set_extmark(preview_buf, ns_id, row0, 0, {
        virt_text = {
          { lnum_str .. " ", "ChronicleDiffLineNr" },
          { "- ", "ChronicleDiffDelSign" },
        },
        virt_text_pos = "inline",
        line_hl_group = "ChronicleDiffDelLine",
        priority = 90,
      })
      if meta.inline then
        for _, sp in ipairs(meta.inline) do
          pcall(vim.api.nvim_buf_set_extmark, preview_buf, ns_id, row0, sp[1], {
            end_col = sp[2],
            hl_group = "ChronicleDiffDelInline",
            priority = 200,
          })
        end
      end
    else
      vim.api.nvim_buf_set_extmark(preview_buf, ns_id, row0, 0, {
        virt_text = {
          { lnum_str .. " │ ", "ChronicleDiffLineNr" },
        },
        virt_text_pos = "inline",
        priority = 90,
      })
    end
  end

  vim.bo[preview_buf].modifiable = false
  return total_added, total_removed
end

return M
