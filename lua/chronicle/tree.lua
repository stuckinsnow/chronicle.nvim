local config = require("chronicle.config")

local M = {}

---@class ChronicleNode
---@field seq integer
---@field parent integer?
---@field children integer[]
---@field time integer
---@field save integer?
---@field is_current boolean
---@field is_head boolean
---@field is_git_head? boolean
---@field is_virtual_git? boolean
---@field lines string[]?
---@field added integer
---@field removed integer
---@field symbol string?
---@field snippet string?
---@field meta_done boolean

---@class ChronicleData
---@field bufnr integer
---@field winid integer
---@field filetype string
---@field lang string?
---@field seq_cur integer
---@field seq_last integer
---@field branch_count integer
---@field nodes table<integer, ChronicleNode>
---@field ordered ChronicleNode[] -- descending by seq (newest first)
---@field git_head_lines string[]?

local SYMBOL_NODE_TYPES = {
  function_declaration = true,
  function_definition = true,
  function_item = true,
  function_statement = true,
  local_function = true,
  method_declaration = true,
  method_definition = true,
  class_declaration = true,
  class_definition = true,
  struct_item = true,
  enum_item = true,
  trait_item = true,
  impl_item = true,
  interface_declaration = true,
  type_alias_declaration = true,
  module = true,
  namespace_definition = true,
  section = true,
  atx_heading = true,
  pair = true,
  field = true,
}

---Extract a concise human-readable name from a Treesitter declaration node.
---@param node TSNode
---@param src string
---@return string?
local function extract_node_name(node, src)
  local name_fields = { "name", "declarator", "key", "type" }
  for _, field in ipairs(name_fields) do
    local child = node:field(field)[1]
    if child then
      local text = vim.treesitter.get_node_text(child, src)
      if text and text ~= "" then
        text = text:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
        -- Trim parameter lists or long signatures
        text = text:match("^([^%(%{]+)") or text
        text = text:gsub("%s+$", "")
        if #text > 28 then
          text = text:sub(1, 27) .. "…"
        end
        if text ~= "" then
          return text
        end
      end
    end
  end

  -- Fallback: first identifier child
  for child in node:iter_children() do
    local t = child:type()
    if t == "identifier" or t == "property_identifier" or t == "field_identifier" or t == "type_identifier" then
      local text = vim.treesitter.get_node_text(child, src)
      if text and text ~= "" then
        if #text > 28 then
          text = text:sub(1, 27) .. "…"
        end
        return text
      end
    end
  end

  return nil
end

---Find the enclosing Treesitter symbol for a 1-indexed line in `text`.
---@param text string
---@param lang string?
---@param line1 integer
---@return string?
local function find_ts_symbol(text, lang, line1)
  if not lang or lang == "" or text == "" then
    return nil
  end
  local ok_parser, parser = pcall(vim.treesitter.get_string_parser, text, lang)
  if not ok_parser or not parser then
    return nil
  end
  local ok_parse, trees = pcall(parser.parse, parser)
  if not ok_parse or not trees or not trees[1] then
    return nil
  end

  local root = trees[1]:root()
  local row = math.max(0, line1 - 1)
  local node = root:named_descendant_for_range(row, 0, row, 0)
  while node do
    local ntype = node:type()
    if SYMBOL_NODE_TYPES[ntype] then
      local name = extract_node_name(node, text)
      if name then
        return name
      end
    end
    node = node:parent()
  end
  return nil
end

---Extract a clean single-line snippet fallback from changed lines.
---@param lines string[]
---@param start_line integer
---@param count integer
---@return string?
local function extract_snippet(lines, start_line, count)
  local last = math.min(#lines, start_line + math.max(count, 1) - 1)
  for i = math.max(1, start_line), last do
    local trimmed = (lines[i] or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if trimmed ~= "" then
      if #trimmed > 28 then
        trimmed = trimmed:sub(1, 27) .. "…"
      end
      return trimmed
    end
  end
  return nil
end

---Format unix timestamp as compact relative time.
---@param ts integer
---@param now integer
---@return string
function M.format_relative_time(ts, now)
  if not ts or ts == 0 then
    return "init"
  end
  local diff = math.max(0, now - ts)
  if diff < 5 then
    return "now"
  elseif diff < 60 then
    return string.format("%ds", diff)
  elseif diff < 3600 then
    return string.format("%dm", math.floor(diff / 60))
  elseif diff < 86400 then
    return string.format("%dh", math.floor(diff / 3600))
  else
    return string.format("%dd", math.floor(diff / 86400))
  end
end

---Recursively walk vim.fn.undotree().entries and populate `nodes`.
---@param entries table[]
---@param parent_seq integer
---@param seq_cur integer
---@param nodes table<integer, ChronicleNode>
local function walk_entries(entries, parent_seq, seq_cur, nodes)
  local prev_seq = parent_seq
  for _, entry in ipairs(entries) do
    local seq = entry.seq
    -- Alternative branches on `entry` diverge from `entry`'s parent (`prev_seq`)
    if entry.alt and #entry.alt > 0 then
      walk_entries(entry.alt, prev_seq, seq_cur, nodes)
    end

    if not nodes[seq] then
      nodes[seq] = {
        seq = seq,
        parent = prev_seq,
        children = {},
        time = entry.time or 0,
        save = entry.save,
        is_current = (seq == seq_cur),
        is_head = false,
        lines = nil,
        added = 0,
        removed = 0,
        symbol = nil,
        snippet = nil,
        meta_done = false,
      }
      if nodes[prev_seq] then
        table.insert(nodes[prev_seq].children, seq)
      end
    end

    prev_seq = seq
  end
end

---Compute diffstat and symbol/snippet for a node against its parent.
---@param node ChronicleNode
---@param parent_node ChronicleNode?
---@param lang string?
function M.compute_node_meta(node, parent_node, lang)
  if node.meta_done or node.seq == 0 then
    node.meta_done = true
    return
  end
  if not node.lines then
    node.meta_done = true
    return
  end
  local new_lines = node.lines
  local old_lines = (parent_node and parent_node.lines) or {}

  local old_text = table.concat(old_lines, "\n")
  local new_text = table.concat(new_lines, "\n")

  if old_text == new_text then
    node.added = 0
    node.removed = 0
    node.meta_done = true
    return
  end

  local hunks = vim.diff(old_text, new_text, {
    result_type = "indices",
    algorithm = "histogram",
  })

  local added, removed = 0, 0
  for _, h in ipairs(hunks) do
    removed = removed + h[2]
    added = added + h[4]
  end
  node.added = added
  node.removed = removed

  local first = hunks[1]
  if first then
    local target_line = first[3] > 0 and first[3] or math.max(1, first[1])
    local target_text = first[4] > 0 and new_text or old_text
    local target_lines = first[4] > 0 and new_lines or old_lines
    local target_count = first[4] > 0 and first[4] or first[2]

    node.symbol = find_ts_symbol(target_text, lang, target_line)
    if not node.symbol then
      node.snippet = extract_snippet(target_lines, target_line, target_count)
    end
  end
  node.meta_done = true
end

---Asynchronously compute diffstats & Treesitter symbols in chunks.
---@param data ChronicleData
---@param opts { chunk_size?: integer, delay_ms?: integer, on_chunk?: fun(done: integer, total: integer), on_done?: fun() }
---@return fun() cancel
function M.compute_meta_async(data, opts)
  opts = opts or {}
  local chunk_size = math.max(1, opts.chunk_size or config.options.chunk_size or 50)
  local delay_ms = opts.delay_ms or config.options.chunk_delay_ms or 10

  local total = #data.ordered
  local idx = 1
  local cancelled = false
  local timer = (vim.uv or vim.loop).new_timer()

  local function stop()
    cancelled = true
    if timer and not timer:is_closing() then
      timer:stop()
      timer:close()
    end
  end

  local function step()
    if cancelled then
      return
    end
    local processed = 0
    while idx <= total and processed < chunk_size do
      local node = data.ordered[idx]
      if not node.meta_done then
        local parent_node = node.parent and data.nodes[node.parent] or nil
        M.compute_node_meta(node, parent_node, data.lang)
        processed = processed + 1
      end
      idx = idx + 1
    end

    local done_count = math.min(idx - 1, total)
    if opts.on_chunk then
      opts.on_chunk(done_count, total)
    end

    if idx > total then
      stop()
      if opts.on_done then
        opts.on_done()
      end
    end
  end

  timer:start(0, delay_ms, vim.schedule_wrap(step))
  return stop
end

---Read the file's git HEAD contents in memory, or nil if not tracked in git.
---@param bufnr integer
---@return string[]?, string?
local function read_git_head(bufnr)
  if not config.options.show_git_head then
    return nil, nil
  end
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == "" then
    return nil, nil
  end
  local full = vim.fn.fnamemodify(path, ":p")
  local dir = vim.fn.fnamemodify(full, ":h")
  local git_marker = vim.fs.find(".git", { path = dir, upward = true })[1]
  if not git_marker then
    return nil, nil
  end
  local root = vim.fn.fnamemodify(git_marker, ":h")
  local rel = full:sub(#root + 2)
  if rel == "" then
    return nil, nil
  end

  local res = vim.system({ "git", "-C", root, "show", "HEAD:" .. rel }, { text = true }):wait()
  if res.code ~= 0 or not res.stdout then
    return nil, nil
  end

  local stdout = res.stdout
  if stdout:sub(-1) == "\n" then
    stdout = stdout:sub(1, -2)
  end
  local lines = vim.split(stdout, "\n", { plain = true })
  return lines, stdout
end

---Capture full undo tree data + snapshots for `bufnr` safely.
---@param bufnr integer
---@param winid integer
---@return ChronicleData?, string?
function M.collect(bufnr, winid)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return nil, "Invalid buffer"
  end
  if not vim.bo[bufnr].modifiable then
    return nil, "Buffer is not modifiable"
  end

  local raw = vim.api.nvim_buf_call(bufnr, function()
    return vim.fn.undotree()
  end)

  local seq_cur = raw.seq_cur or 0
  local nodes = {}
  nodes[0] = {
    seq = 0,
    parent = nil,
    children = {},
    time = 0,
    save = nil,
    is_current = (seq_cur == 0),
    is_head = false,
    lines = nil,
    added = 0,
    removed = 0,
    symbol = nil,
    snippet = "initial state",
    meta_done = true,
  }

  walk_entries(raw.entries or {}, 0, seq_cur, nodes)

  -- Build descending ordered list and count branch heads
  local ordered = {}
  local branch_count = 0
  for _, node in pairs(nodes) do
    node.is_head = (#node.children == 0)
    if node.is_head and node.seq ~= 0 then
      branch_count = branch_count + 1
    end
    table.insert(ordered, node)
  end
  table.sort(ordered, function(a, b)
    return a.seq > b.seq
  end)
  if branch_count == 0 then
    branch_count = 1
  end

  local ft = vim.bo[bufnr].filetype
  local lang = ft ~= "" and vim.treesitter.language.get_lang(ft) or nil

  -- Capture buffer snapshots safely inside eventignore="all"
  local saved_ei = vim.o.eventignore
  local saved_view = vim.api.nvim_win_is_valid(winid)
      and vim.api.nvim_win_call(winid, function()
        return vim.fn.winsaveview()
      end)
    or nil

  local ok, err = pcall(function()
    vim.o.eventignore = "all"
    vim.api.nvim_buf_call(bufnr, function()
      for _, node in ipairs(ordered) do
        if node.seq == 0 then
          vim.cmd("silent! undo 0")
        else
          vim.cmd("silent! undo " .. node.seq)
        end
        node.lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
      end
      -- Restore exact original state
      if seq_cur == 0 then
        vim.cmd("silent! undo 0")
      else
        vim.cmd("silent! undo " .. seq_cur)
      end
    end)
  end)

  vim.o.eventignore = saved_ei
  if saved_view and vim.api.nvim_win_is_valid(winid) then
    vim.api.nvim_win_call(winid, function()
      vim.fn.winrestview(saved_view)
    end)
  end

  if not ok then
    return nil, "Failed to read undo states: " .. tostring(err)
  end

  -- Check git HEAD and tag matching undo node (or pin virtual HEAD node at bottom)
  local git_head_lines, git_head_text = read_git_head(bufnr)
  if git_head_lines and git_head_text then
    local matched = false
    for _, node in ipairs(ordered) do
      if node.lines and table.concat(node.lines, "\n") == git_head_text then
        node.is_git_head = true
        matched = true
        break
      end
    end
    if not matched then
      local cur_lines = (nodes[seq_cur] and nodes[seq_cur].lines) or {}
      local cur_text = table.concat(cur_lines, "\n")
      local added, removed = 0, 0
      if cur_text ~= git_head_text then
        local hunks = vim.diff(git_head_text, cur_text, {
          result_type = "indices",
          algorithm = "histogram",
        })
        for _, h in ipairs(hunks) do
          removed = removed + h[2]
          added = added + h[4]
        end
      end
      local git_node = {
        seq = -1,
        parent = nil,
        children = {},
        time = 0,
        save = nil,
        is_current = false,
        is_head = false,
        is_git_head = true,
        is_virtual_git = true,
        lines = git_head_lines,
        added = added,
        removed = removed,
        symbol = nil,
        snippet = "git HEAD",
        meta_done = true,
      }
      nodes[-1] = git_node
      table.insert(ordered, git_node)
    end
  end

  return {
    bufnr = bufnr,
    winid = winid,
    filetype = ft,
    lang = lang,
    seq_cur = seq_cur,
    seq_last = raw.seq_last or 0,
    branch_count = branch_count,
    nodes = nodes,
    ordered = ordered,
    git_head_lines = git_head_lines,
  }, nil
end

return M
