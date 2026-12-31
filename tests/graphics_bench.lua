-- Measure client-side work with terminal output stubbed; not terminal draw latency.
vim.opt.runtimepath:prepend(vim.uv.cwd())
vim.o.termguicolors = true
local capabilities = require("render_latex.graphics_capabilities")
local backend = vim.env.RENDER_LATEX_BENCH_KITTY
local kitty = backend and dofile(backend) or require("render_latex.image_backends.kitty")
vim.env.TMUX = nil
local sends, bytes = 0, 0
vim.api.nvim_ui_send = function(sequence)
  sends, bytes = sends + 1, bytes + #sequence
end
local buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$", "x", "$$" })
local results = {}
for _, mode in ipairs({ "absolute", "placeholder" }) do
  if mode == "absolute" or not backend then
    capabilities.supports = function()
      return mode == "placeholder"
    end
    local samples = {}
    sends, bytes = 0, 0
    for _ = 1, 100 do
      local start = vim.uv.hrtime()
      kitty.begin_batch()
      local opts = { row = 1, col = 1, width = 10, height = 3 }
      if mode == "placeholder" then
        opts.anchor_buf, opts.anchor_row = buf, 0
        opts.anchor_win, opts.anchor_offset = vim.api.nvim_get_current_win(), 0
      end
      local id = kitty.set(string.rep("x", 8192), opts)
      for row = 2, 11 do
        opts.row = row
        kitty.set(id, opts)
      end
      kitty.del(id)
      kitty.flush_batch()
      samples[#samples + 1] = (vim.uv.hrtime() - start) / 1e6
    end
    table.sort(samples)
    results[#results + 1] = {
      mode = mode,
      median_ms = samples[50],
      p95_ms = samples[95],
      sends = sends,
      bytes = bytes,
      cycles = 100,
      updates_per_cycle = 10,
    }
  end
end
print(vim.json.encode(results))
vim.cmd("qa!")
