local M = {}

local features = {
  placeholders = { action = "T", keys = { U = "1" } },
  relative = { action = "p", keys = { P = "1", Q = "1" } },
  transient = { action = "t", keys = { N = "1" } },
}
local values = {}
local requests = {}
local started = false
local autocmd
local timer
local next_id = 73400

local function cleanup()
  if autocmd then
    pcall(vim.api.nvim_del_autocmd, autocmd)
    autocmd = nil
  end
  if timer then
    timer:stop()
    timer:close()
    timer = nil
  end
  requests = {}
end

function M.status()
  return {
    placeholders = values.placeholders or "unknown",
    relative = values.relative or "unknown",
    transient = values.transient or "unknown",
    probing = autocmd ~= nil,
  }
end

function M.supports(feature)
  return values[feature] == "supported"
end

function M.start(send)
  if started then
    return
  end
  started = true
  -- Multiplexers may intercept responses. Unknown never implies support.
  if
    not require("render_latex.compat").supports_graphics_queries() or (vim.env.TMUX or "") ~= ""
  then
    return
  end
  local sequences = {}
  for name, feature in pairs(features) do
    next_id = next_id + 1
    requests[next_id] = name
    local fields = { "a=q", "i=" .. next_id, "e=" .. feature.action }
    for key, value in pairs(feature.keys) do
      fields[#fields + 1] = key .. "=" .. value
    end
    sequences[#sequences + 1] = "\027_G" .. table.concat(fields, ",") .. "\027\\"
  end
  autocmd = vim.api.nvim_create_autocmd("TermResponse", {
    callback = function(ev)
      local sequence = type(ev.data) == "table" and ev.data.sequence or ev.data
      if type(sequence) ~= "string" then
        return
      end
      -- Neovim strips the terminator from TermResponse sequences.
      if sequence:sub(-2) ~= "\027\\" then
        sequence = sequence .. "\027\\"
      end
      for control, message in sequence:gmatch("\027_G([^;\027]*);([^\027]*)\027\\") do
        local fields = {}
        for key, value in control:gmatch("([%a])=([^,]+)") do
          fields[key] = value
        end
        local id = tonumber(fields.i)
        local name = requests[id]
        if id and name then
          local feature = features[name]
          if fields.e == feature.action then
            local supported = message == "OK"
            for key, value in pairs(feature.keys) do
              supported = supported and fields[key] == value
            end
            values[name] = supported and "supported" or "unsupported"
          end
          requests[id] = nil
        end
      end
      if next(requests) == nil then
        cleanup()
      end
    end,
  })
  timer = vim.uv.new_timer()
  local active_timer = timer
  timer:start(
    500,
    0,
    vim.schedule_wrap(function()
      if timer == active_timer then
        cleanup()
      end
    end)
  )
  local ok, sent = pcall(send, table.concat(sequences) .. "\027[c")
  if not ok or sent == false then
    cleanup()
  end
end

function M.reset_for_tests()
  cleanup()
  started = false
  values = {}
end

return M
