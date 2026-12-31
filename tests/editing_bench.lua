-- Diagnostic benchmark; correctness and bounded work are covered by regression tests.
local root = vim.env.RENDER_LATEX_BENCH_ROOT or vim.uv.cwd()
local without_plugin = vim.env.RENDER_LATEX_BENCH_NO_PLUGIN == "1"
vim.opt.runtimepath:prepend(root)
local detect = not without_plugin and require("render_latex.detect") or nil
local source = vim.fn.readfile("repro/long-note.md")
local lines = {}
for _ = 1, 40 do
  vim.list_extend(lines, source)
end
local results = {}

local function fingerprint(equations)
  local values = {}
  for _, equation in ipairs(equations) do
    values[#values + 1] = {
      equation.start_row,
      equation.end_row,
      equation.text,
      equation.delimiter,
      equation.quoted == true,
    }
  end
  return vim.fn.sha256(vim.json.encode(values))
end

for _, case in ipairs({
  { name = "prose", row = 6 },
  { name = "equation", row = 9 },
  { name = "delimiter", row = 10 },
}) do
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].filetype = "markdown"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  local equations = detect and detect.scan(buf) or nil
  local edited_fingerprint, edited_count
  local function edit(capture_result)
    vim.api.nvim_buf_set_lines(
      buf,
      case.row,
      case.row + 1,
      false,
      { lines[case.row + 1] .. " edit" }
    )
    if detect then
      equations = detect.update(equations, buf, case.row, case.row, case.row)
      if capture_result then
        edited_fingerprint, edited_count = fingerprint(equations), #equations
      end
    end
    vim.api.nvim_buf_set_lines(buf, case.row, case.row + 1, false, { lines[case.row + 1] })
    if detect then
      equations = detect.update(equations, buf, case.row, case.row, case.row)
    end
  end
  edit(true)
  for _ = 1, 3 do
    edit()
  end
  local previous_get_lines = vim.api.nvim_buf_get_lines
  local previous_parser = vim.treesitter.get_parser
  local full_reads, parser_requests = 0, 0
  vim.api.nvim_buf_get_lines = function(buffer, first, last, strict)
    if buffer == buf and first == 0 and last == -1 then
      full_reads = full_reads + 1
    end
    return previous_get_lines(buffer, first, last, strict)
  end
  vim.treesitter.get_parser = function(...)
    parser_requests = parser_requests + 1
    return previous_parser(...)
  end
  local samples = {}
  local ok, err = pcall(function()
    for index = 1, 20 do
      local start = vim.uv.hrtime()
      edit()
      samples[index] = (vim.uv.hrtime() - start) / 1e6
    end
  end)
  vim.api.nvim_buf_get_lines = previous_get_lines
  vim.treesitter.get_parser = previous_parser
  assert(ok, err)
  assert(vim.deep_equal(lines, vim.api.nvim_buf_get_lines(buf, 0, -1, false)))
  table.sort(samples)
  results[#results + 1] = {
    workload = case.name,
    median_ms = samples[10],
    p95_ms = samples[19],
    max_ms = samples[20],
    full_buffer_reads = full_reads,
    parser_requests = parser_requests,
    samples = #samples,
    edits_per_sample = 2,
    edited_equation_count = edited_count,
    edited_fingerprint = edited_fingerprint,
    restored_equation_count = equations and #equations or nil,
    restored_fingerprint = equations and fingerprint(equations) or nil,
  }
  vim.api.nvim_buf_delete(buf, { force = true })
end

print(vim.json.encode({
  lines = #lines,
  root = root,
  without_plugin = without_plugin,
  results = results,
}))
