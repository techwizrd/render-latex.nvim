---@module 'luassert'

local detect = require("render_latex.detect")

describe("render_latex detection work", function()
  it("does not reread the whole note after a same-height ordinary edit", function()
    local buf = vim.api.nvim_create_buf(false, true)
    local lines = {}
    for index = 1, 8000 do
      lines[index] = "paragraph"
    end
    lines[10], lines[11], lines[12] = "$$", "x", "$$"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    local indexed = detect.scan(buf)
    vim.api.nvim_buf_set_lines(buf, 10, 11, false, { "x+1" })
    local previous_get_lines = vim.api.nvim_buf_get_lines
    local full_reads = 0
    vim.api.nvim_buf_get_lines = function(buffer, first, last, strict)
      if buffer == buf and first == 0 and last == -1 then
        full_reads = full_reads + 1
      end
      return previous_get_lines(buffer, first, last, strict)
    end
    local ok, err = pcall(function()
      local updated = detect.update(indexed, buf, 10, 10, 10)
      assert.are.equal("x+1", updated[1].text)
      detect.inline_ranges(buf, { { start_row = 0, end_row = 30 } })
      assert.are.equal(0, full_reads)
    end)
    vim.api.nvim_buf_get_lines = previous_get_lines
    vim.api.nvim_buf_delete(buf, { force = true })
    if not ok then
      error(err)
    end
  end)

  it("keeps multiline display math detectable when Tree-sitter is unavailable", function()
    local previous_parser = vim.treesitter.get_parser
    vim.treesitter.get_parser = function()
      error("Tree-sitter unavailable")
    end
    local buffers = {}
    local ok, err = pcall(function()
      for _, lines in ipairs({ { "$$x", "y", "$$" }, { "> $$x", "> y", "> $$" } }) do
        local buf = vim.api.nvim_create_buf(false, true)
        buffers[#buffers + 1] = buf
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
        local equations = detect.scan(buf)
        assert.are.equal(1, #equations)
        assert.are.equal("x\ny", equations[1].text)
        assert.are.equal(0, equations[1].start_row)
        assert.are.equal(2, equations[1].end_row)
      end
    end)
    vim.treesitter.get_parser = previous_parser
    for _, buf in ipairs(buffers) do
      vim.api.nvim_buf_delete(buf, { force = true })
    end
    if not ok then
      error(err)
    end
  end)

  it("keeps incremental context equivalent to a fresh scan across Markdown edits", function()
    for _, edit in ipairs({
      { row = 1, text = "edited prose" },
      { row = 4, text = "x+1" },
      { row = 5, text = "y" },
      { row = 8, text = "inside changed fence" },
      { row = 8, text = "```" },
      { row = 11, text = "edited comment" },
      { row = 11, text = "%%" },
      { row = 14, text = "unindented" },
      { row = 13, text = "    indented" },
      { row = 17, text = "| changed | value |" },
      { row = 16, text = "not a table delimiter" },
    }) do
      local lines = {
        "heading",
        "plain",
        "",
        "$$",
        "x",
        "$$",
        "",
        "```",
        "code",
        "```",
        "%%",
        "comment",
        "%%",
        "",
        "    code",
        "| a | b |",
        "| --- | --- |",
        "| x | y |",
      }
      local buf = vim.api.nvim_create_buf(false, true)
      local fresh = vim.api.nvim_create_buf(false, true)
      local ok, err = pcall(function()
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
        local indexed = detect.scan(buf)
        vim.api.nvim_buf_set_lines(buf, edit.row, edit.row + 1, false, { edit.text })
        local updated = detect.update(indexed, buf, edit.row, edit.row, edit.row)
        lines[edit.row + 1] = edit.text
        vim.api.nvim_buf_set_lines(fresh, 0, -1, false, lines)
        assert.are.same(detect.scan(fresh), updated)
        assert.are.same(detect.inline(fresh), detect.inline(buf))
      end)
      vim.api.nvim_buf_delete(buf, { force = true })
      vim.api.nvim_buf_delete(fresh, { force = true })
      if not ok then
        error(err)
      end
    end
  end)

  it("retains Tree-sitter matches when a closing display delimiter has trailing text", function()
    local previous_parser = vim.treesitter.get_parser
    local previous_query = vim.treesitter.query.parse
    local buffers = {}
    local node = {
      range = function()
        return 0, 0, 2, 2
      end,
    }
    local tree = {
      root = function()
        return node
      end,
    }
    local child = {
      parse = function()
        return { tree }
      end,
    }
    vim.treesitter.get_parser = function()
      return {
        parse = function() end,
        children = function()
          return { markdown_inline = child }
        end,
      }
    end
    vim.treesitter.query.parse = function()
      return {
        iter_captures = function()
          local visited = false
          return function()
            if not visited then
              visited = true
              return 1, node
            end
          end
        end,
      }
    end
    local ok, err = pcall(function()
      local candidate = dofile(vim.uv.cwd() .. "/lua/render_latex/detect.lua")
      for _, quoted in ipairs({ false, true }) do
        local prefix = quoted and "> " or ""
        node.range = function()
          return 0, 0, 2, #prefix + 2
        end
        local buf = vim.api.nvim_create_buf(false, true)
        buffers[#buffers + 1] = buf
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
          prefix .. "$$",
          prefix .. "x",
          prefix .. "$$ suffix",
        })
        local equations = candidate.scan(buf)
        assert.are.equal(1, #equations)
        assert.are.equal("x", equations[1].text)
        assert.are.equal(0, equations[1].start_row)
        assert.are.equal(2, equations[1].end_row)
        assert.are.equal(quoted, equations[1].quoted)
      end
    end)
    vim.treesitter.get_parser = previous_parser
    vim.treesitter.query.parse = previous_query
    for _, buf in ipairs(buffers) do
      vim.api.nvim_buf_delete(buf, { force = true })
    end
    if not ok then
      error(err)
    end
  end)
end)
