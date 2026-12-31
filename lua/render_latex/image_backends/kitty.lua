local bit = require("bit")

local M = {}

local state = {}
local next_id = nil
local allocated_ids = {}
local allocated_count = 0
local MAX_ID = 0xFFFFFF
local pid_bits = 10
local cached_pid = nil
local batch_depth = 0
local batch_queue = {}
local anchor_ns = vim.api.nvim_create_namespace("render-latex-kitty-anchors")
local draw_ns = vim.api.nvim_create_namespace("render-latex-kitty-placeholders")
local windows = {}
-- Clearing a highlight's attributes does not unregister its name in Neovim.
local free_highlights = {}
local next_highlight = 0
local placeholder = vim.fn.nr2char(0x10EEEE) .. "\204\133\204\133"

vim.api.nvim_set_decoration_provider(draw_ns, {
  on_win = function(_, winid, bufnr, top, bottom)
    local entries = windows[winid]
    if entries == nil then
      return false
    end
    for _, entry in pairs(entries) do
      if entry.opts.anchor_buf == bufnr then
        local pos = vim.api.nvim_buf_get_extmark_by_id(bufnr, anchor_ns, entry.anchor_mark, {})
        if #pos > 0 and pos[1] >= top and pos[1] < bottom then
          vim.api.nvim_buf_set_extmark(bufnr, draw_ns, pos[1], 0, {
            ephemeral = true,
            virt_text = { { placeholder, entry.highlight } },
            virt_text_pos = "overlay",
            virt_text_win_col = 0,
            hl_mode = "replace",
            priority = 260,
          })
        end
      end
    end
  end,
})

local function current_pid_bits()
  if cached_pid ~= nil then
    return cached_pid
  end

  local pid = vim.fn.getpid()
  cached_pid = bit.band(bit.bxor(pid, bit.rshift(pid, 5), bit.rshift(pid, pid_bits)), 0x3FF)
  return cached_pid
end

local function generate_id()
  if next_id == nil then
    next_id = bit.lshift(current_pid_bits(), 24 - pid_bits) + 30
  end
  if allocated_count == MAX_ID then
    error("Kitty graphics ID capacity exhausted; close rendered buffers before retrying")
  end
  -- The PID is a starting offset, not a bitfield that can overlap the counter.
  repeat
    next_id = next_id % MAX_ID + 1
  until not allocated_ids[next_id]
  allocated_ids[next_id] = true
  allocated_count = allocated_count + 1
  return next_id
end

local function release_id(id)
  if id ~= nil and allocated_ids[id] then
    allocated_ids[id] = nil
    allocated_count = allocated_count - 1
  end
end

local function seq(control, payload)
  local parts = { "\027_G" }
  local tmp = {}
  for key, value in pairs(control) do
    tmp[#tmp + 1] = key .. "=" .. value
  end
  if #tmp > 0 then
    parts[#parts + 1] = table.concat(tmp, ",")
  end
  if payload and payload ~= "" then
    parts[#parts + 1] = ";"
    parts[#parts + 1] = payload
  end
  parts[#parts + 1] = "\027\\"
  return table.concat(parts)
end

local function tmux_wrap(data)
  if vim.env.TMUX == nil or vim.env.TMUX == "" then
    return data
  end

  local rep = tonumber(vim.env.TMUX_NEST_COUNT) or 1
  local wrapped = data:gsub("\027", string.rep("\027", 2 ^ rep))
  local header, tail = "", ""
  for index = 1, rep do
    header = header .. string.rep("\027", 2 ^ (index - 1)) .. "Ptmux;"
    tail = tail .. string.rep("\027", 2 ^ (rep - index)) .. "\\"
  end
  return header .. wrapped .. tail
end

local function send(data)
  data = tmux_wrap(data)
  if type(vim.api.nvim_ui_send) == "function" then
    vim.api.nvim_ui_send(data)
    return
  end

  local stderr = tonumber(vim.v.stderr)
  if type(vim.api.nvim_chan_send) == "function" and stderr ~= nil and stderr > 0 then
    vim.api.nvim_chan_send(stderr, data)
    return
  end

  error("raw terminal output is unavailable for Kitty graphics")
end

local function send_batched(data)
  if batch_depth > 0 then
    batch_queue[#batch_queue + 1] = data
    return
  end
  send(data)
end

local function transmit(img_id, data, transient)
  local chunk_size = 4096
  local base64_data = vim.base64.encode(data)
  local pos = 1
  while pos <= #base64_data do
    local end_pos = math.min(pos + chunk_size - 1, #base64_data)
    local chunk = base64_data:sub(pos, end_pos)
    local is_last = end_pos >= #base64_data
    local control = { m = is_last and "0" or "1" }
    if pos == 1 then
      control.f = "100"
      control.a = "t"
      control.t = "d"
      control.i = img_id
      control.q = "2"
      if transient then
        control.N = "1"
      end
    end
    send_batched(seq(control, chunk))
    pos = end_pos + 1
  end
end

local function place(img_id, placement_id, opts)
  local control = {
    a = "p",
    i = img_id,
    p = placement_id,
    C = "1",
    q = "2",
  }
  if opts.width then
    control.c = opts.width
  end
  if opts.height then
    control.r = opts.height
  end
  if opts.zindex then
    control.z = opts.zindex
  end

  local cursor = table.concat({
    "\0277",
    "\027[?25l",
    string.format("\027[%d;%dH", opts.row or 1, opts.col or 1),
    seq(control),
    "\0278",
    "\027[?25h",
  })
  send_batched(cursor)
end

local function release_highlight(entry)
  if entry.highlight == nil then
    return
  end
  vim.api.nvim_set_hl(0, entry.highlight, {})
  free_highlights[#free_highlights + 1] = entry.highlight
  entry.highlight = nil
end

local function clear_anchor(entry, id)
  if entry.anchor_img == nil then
    return
  end
  if vim.api.nvim_buf_is_valid(entry.opts.anchor_buf) then
    pcall(vim.api.nvim_buf_del_extmark, entry.opts.anchor_buf, anchor_ns, entry.anchor_mark)
  end
  local window = windows[entry.opts.anchor_win]
  if window then
    window[id] = nil
    if next(window) == nil then
      windows[entry.opts.anchor_win] = nil
    end
  end
  local anchor_img = entry.anchor_img
  release_id(anchor_img)
  release_highlight(entry)
  entry.anchor_img = nil
  entry.anchor_mark = nil
  send_batched(seq({ a = "d", d = "I", i = anchor_img, q = "2" }))
end

local function place_entry(entry, id, opts)
  local capabilities = require("render_latex.graphics_capabilities")
  local anchored = type(opts.anchor_buf) == "number"
    and vim.o.termguicolors
    and capabilities.supports("placeholders")
    and capabilities.supports("relative")
  if not anchored then
    place(entry.img_id, id, opts)
    -- Detach the child before deleting its parent, which also deletes children.
    clear_anchor(entry, id)
  else
    local previous = entry.opts
    if
      entry.anchor_img
      and previous.anchor_buf == opts.anchor_buf
      and previous.anchor_win == opts.anchor_win
      and previous.anchor_row == opts.anchor_row
      and previous.anchor_offset == opts.anchor_offset
      and previous.width == opts.width
      and previous.height == opts.height
      and previous.zindex == opts.zindex
    then
      entry.opts = opts
      return
    end
    -- Cleanup must use the new buffer even if creating its anchor fails.
    entry.opts = opts
    if entry.anchor_img == nil then
      entry.anchor_img = generate_id()
      entry.highlight = table.remove(free_highlights)
      if entry.highlight == nil then
        next_highlight = next_highlight + 1
        entry.highlight = "RenderLatexAnchor" .. next_highlight
      end
      vim.api.nvim_set_hl(0, entry.highlight, { fg = entry.anchor_img, nocombine = true })
      send_batched(seq({ a = "t", f = 32, s = 1, v = 1, i = entry.anchor_img, q = 2 }, "AAAAAA=="))
      send_batched(seq({ a = "p", U = 1, i = entry.anchor_img, p = 1, c = 1, r = 1, q = 2 }))
    end
    entry.anchor_mark =
      vim.api.nvim_buf_set_extmark(opts.anchor_buf, anchor_ns, opts.anchor_row, 0, {
        id = entry.anchor_mark,
      })
    windows[opts.anchor_win] = windows[opts.anchor_win] or {}
    windows[opts.anchor_win][id] = entry
    send_batched(seq({
      a = "p",
      i = entry.img_id,
      p = id,
      P = entry.anchor_img,
      Q = 1,
      H = opts.anchor_offset,
      c = opts.width,
      r = opts.height,
      z = opts.zindex,
      q = 2,
    }))
  end
  entry.opts = opts
end

function M.set(data_or_id, opts)
  opts = opts or {}
  if type(data_or_id) == "string" then
    local placement_id
    local entry = {
      opts = vim.deepcopy(opts),
    }
    local transient = opts.transient
      and require("render_latex.graphics_capabilities").supports("transient")
    local ok, err = pcall(function()
      entry.img_id = generate_id()
      placement_id = generate_id()
      transmit(entry.img_id, data_or_id, transient)
      place_entry(entry, placement_id, entry.opts)
    end)
    if not ok then
      pcall(clear_anchor, entry, placement_id)
      release_highlight(entry)
      release_id(entry.anchor_img)
      if entry.img_id ~= nil then
        pcall(send_batched, seq({ a = "d", d = "I", i = entry.img_id, q = 2 }))
      end
      release_id(entry.img_id)
      release_id(placement_id)
      error(err)
    end
    state[placement_id] = entry
    return placement_id
  end

  local entry = state[data_or_id]
  assert(entry ~= nil, "invalid image id: " .. tostring(data_or_id))
  place_entry(entry, data_or_id, vim.tbl_extend("force", entry.opts, opts))
  return data_or_id
end

function M.get(id)
  local entry = state[id]
  return entry and vim.deepcopy(entry.opts) or nil
end

function M.restore_highlights()
  for _, entry in pairs(state) do
    if entry.anchor_img ~= nil and entry.highlight ~= nil then
      vim.api.nvim_set_hl(0, entry.highlight, { fg = entry.anchor_img, nocombine = true })
    end
  end
end

function M.del(id)
  if id == math.huge then
    local has_ids = next(state) ~= nil
    local failure
    for owned_id in pairs(state) do
      local ok, err = pcall(M.del, owned_id)
      if not ok and failure == nil then
        failure = err
      end
    end
    if failure ~= nil then
      error(failure)
    end
    return has_ids
  end

  local entry = state[id]
  if entry == nil then
    return false
  end

  local ok, err = pcall(clear_anchor, entry, id)
  release_id(entry.img_id)
  release_id(id)
  state[id] = nil
  local sent, send_err = pcall(send_batched, seq({ a = "d", d = "I", i = entry.img_id, q = "2" }))
  if not ok then
    error(err)
  end
  if not sent then
    error(send_err)
  end
  return true
end

function M.begin_batch()
  batch_depth = batch_depth + 1
end

function M.flush_batch()
  if batch_depth == 0 then
    return
  end

  batch_depth = batch_depth - 1
  if batch_depth > 0 or #batch_queue == 0 then
    return
  end

  local payload = table.concat(batch_queue)
  batch_queue = {}
  send(payload)
end

function M.supported()
  return vim.fn.executable("tmux") == 1 or vim.env.TMUX == nil
end

return M
