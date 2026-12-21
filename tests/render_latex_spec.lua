---@module 'luassert'

local render_latex = require("render_latex")
local annotations = require("render_latex.annotations")
local compat = require("render_latex.compat")
local config = require("render_latex.config")
local detect = require("render_latex.detect")
local image_backend = require("render_latex.image_backend")
local integrations = require("render_latex.integrations")
local install = require("render_latex.install")
local renderer = require("render_latex.renderer")
local sources = require("render_latex.sources")
local tmux = require("render_latex.tmux")
local ui = require("render_latex.ui")
local util = require("render_latex.util")
local viewport = require("render_latex.viewport")
local worker = require("render_latex.worker")

describe("render_latex.detect", function()
  it("falls back when markdown_inline query parsing is unavailable", function()
    local previous_detect = package.loaded["render_latex.detect"]
    local previous_parse = vim.treesitter.query.parse
    vim.treesitter.query.parse = function(lang, query)
      if lang == "markdown_inline" then
        error("missing parser")
      end
      return previous_parse(lang, query)
    end
    package.loaded["render_latex.detect"] = nil

    local ok, fallback_detect = pcall(require, "render_latex.detect")
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$", "x^2", "$$" })
    local equations = ok and fallback_detect.scan(buf) or {}

    package.loaded["render_latex.detect"] = previous_detect
    vim.treesitter.query.parse = previous_parse

    assert.is_true(ok)
    assert.are.equal(1, #equations)
    assert.are.equal("$$", equations[1].delimiter)
    assert.are.equal("x^2", equations[1].text)
  end)

  it("finds $$ display math blocks", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "before",
      "$$",
      "x^2 + y^2",
      "$$",
      "after",
    })

    local equations = detect.scan(buf)
    assert.are.equal(1, #equations)
    assert.are.equal(1, equations[1].start_row)
    assert.are.equal(3, equations[1].end_row)
    assert.are.equal("display", equations[1].kind)
    assert.are.equal("$$", equations[1].delimiter)
  end)

  it("finds single-line $$ display math blocks", function()
    local buf = vim.api.nvim_create_buf(true, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "$$ \\frac{1}{2} $$",
    })

    local equations = detect.scan(buf)
    assert.are.equal(1, #equations)
    assert.are.equal("\\frac{1}{2}", equations[1].text)
  end)

  it("drops display math deleted from the final line", function()
    local buf = vim.api.nvim_create_buf(true, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "before",
      "$$x$$",
    })
    local equations = detect.scan(buf)

    vim.api.nvim_buf_set_lines(buf, 1, 2, false, {})
    equations = detect.update(equations, buf, 1, 1, 0)

    assert.are.equal(0, #equations)
  end)

  it("keeps display math keys stable across text edits", function()
    local buf = vim.api.nvim_create_buf(true, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$", "x^2", "$$" })
    local equations = detect.scan(buf)
    local key = equations[1].key

    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "y^2" })
    equations = detect.update(equations, buf, 1, 1, 1)

    assert.are.equal(1, #equations)
    assert.are.equal(key, equations[1].key)
    assert.are.equal("y^2", equations[1].text)
  end)

  it("shifts cached equations after deleted lines", function()
    local lines = {}
    for index = 1, 60 do
      lines[index] = "line " .. index
    end
    lines[#lines + 1] = "$$x$$"

    local buf = vim.api.nvim_create_buf(true, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    local equations = detect.scan(buf)

    vim.api.nvim_buf_set_lines(buf, 0, 1, false, {})
    equations = detect.update(equations, buf, 0, 0, -1)

    assert.are.equal(1, #equations)
    assert.are.equal(59, equations[1].start_row)
    assert.are.equal(59, equations[1].end_row)
  end)

  it("updates distant equations when multiline context changes", function()
    for _, marker in ipairs({ "```", "~~~", "%%", "---" }) do
      local buf = vim.api.nvim_create_buf(false, true)
      local lines = {}
      for index = 1, 200 do
        lines[index] = "paragraph"
      end
      lines[100] = "$$x$$"
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
      local equations = detect.scan(buf)

      vim.api.nvim_buf_set_lines(buf, 0, 1, false, { marker })
      equations = detect.update(equations, buf, 0, 0, 0)
      assert.are.same(detect.scan(buf), equations)
      assert.are.equal(0, #equations)

      vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "paragraph" })
      equations = detect.update(equations, buf, 0, 0, 0)
      assert.are.same(detect.scan(buf), equations)
      assert.are.equal(1, #equations)
      vim.api.nvim_buf_delete(buf, { force = true })
    end
  end)

  it("finds new display blocks longer than the incremental scan window", function()
    for _, delimiters in ipairs({ { "$$", "$$" }, { "\\[", "\\]" } }) do
      local buf = vim.api.nvim_create_buf(false, true)
      local lines = {}
      for index = 1, 200 do
        lines[index] = "x"
      end
      lines[150] = delimiters[2]
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
      local equations = detect.scan(buf)
      vim.api.nvim_buf_set_lines(buf, 0, 1, false, { delimiters[1] })
      equations = detect.update(equations, buf, 0, 0, 0)
      assert.are.same(detect.scan(buf), equations)
      assert.are.equal(1, #equations)
      assert.are.equal(149, equations[1].end_row)
      vim.api.nvim_buf_delete(buf, { force = true })
    end
  end)

  it("reuses scan context for an unchanged buffer", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "plain", "$$x$$", "$y$" })
    detect.scan(buf)
    local previous_get_lines = vim.api.nvim_buf_get_lines
    local reads = 0
    vim.api.nvim_buf_get_lines = function(...)
      reads = reads + 1
      return previous_get_lines(...)
    end
    local ok, err = pcall(function()
      detect.scan(buf)
      detect.inline(buf)
      detect.inline_ranges(buf, { { start_row = 0, end_row = 2 } })
    end)
    vim.api.nvim_buf_get_lines = previous_get_lines
    vim.api.nvim_buf_delete(buf, { force = true })
    if not ok then
      error(err)
    end
    assert.are.equal(0, reads)
  end)

  it("does not invoke Tree-sitter for ordinary edits and standalone math", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "plain", "$$x$$", "after" })
    local previous_parser = vim.treesitter.get_parser
    local calls = 0
    vim.treesitter.get_parser = function()
      calls = calls + 1
      error("parser should not be needed")
    end
    local ok, equations = pcall(function()
      local indexed = detect.scan(buf)
      vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "edited" })
      return detect.update(indexed, buf, 0, 0, 0)
    end)
    vim.treesitter.get_parser = previous_parser
    vim.api.nvim_buf_delete(buf, { force = true })
    assert.is_true(ok)
    assert.are.equal(1, #equations)
    assert.are.equal(0, calls)
  end)

  it("keeps Tree-sitter detection for embedded display math with a bounded parse", function()
    local previous_module = package.loaded["render_latex.detect"]
    local previous_parser = vim.treesitter.get_parser
    local previous_query = vim.treesitter.query.parse
    local ranges = {}
    local node = {
      range = function()
        return 0, 7, 0, 12
      end,
    }
    local tree = {
      root = function()
        return node
      end,
    }
    local child = {
      parse = function(_, range)
        ranges[#ranges + 1] = range
        return { tree }
      end,
    }
    vim.treesitter.get_parser = function()
      return {
        parse = function(_, range)
          ranges[#ranges + 1] = range
        end,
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
    package.loaded["render_latex.detect"] = nil
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "before $$x$$ after" })
    local ok, equations = pcall(function()
      return require("render_latex.detect").scan(buf)
    end)
    package.loaded["render_latex.detect"] = previous_module
    vim.treesitter.get_parser = previous_parser
    vim.treesitter.query.parse = previous_query
    vim.api.nvim_buf_delete(buf, { force = true })
    assert.is_true(ok)
    assert.are.equal(1, #equations)
    assert.are.equal("x", equations[1].text)
    assert.are.same({ { 0, 0, 1, 0 }, { 0, 0, 1, 0 } }, ranges)
  end)

  it("keeps incremental results equivalent after line-count changes", function()
    for _, edit in ipairs({
      { start = 0, stop = 0, count = 100 },
      { start = 0, stop = 0, count = 2 },
      { start = 0, stop = 80, count = 0 },
      { start = 60, stop = 80, count = 0 },
      { start = 10, stop = 30, count = 90 },
    }) do
      local buf = vim.api.nvim_create_buf(false, true)
      local lines = {}
      for index = 1, 300 do
        lines[index] = "plain"
      end
      lines[52] = "$$x$$"
      lines[101] = "$$y$$"
      lines[250] = "$$z$$"
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
      local indexed = detect.scan(buf)
      local replacement = {}
      for index = 1, edit.count do
        replacement[index] = "inserted"
      end
      vim.api.nvim_buf_set_lines(buf, edit.start, edit.stop, false, replacement)
      local updated =
        detect.update(indexed, buf, edit.start, edit.stop - 1, edit.start + edit.count - 1)
      assert.are.same(detect.scan(buf), updated)
      vim.api.nvim_buf_delete(buf, { force = true })
    end
  end)

  it("extends a long equation around inserted content", function()
    local buf = vim.api.nvim_create_buf(false, true)
    local lines, inserted = {}, {}
    for index = 1, 200 do
      lines[index] = "x"
    end
    for index = 1, 100 do
      inserted[index] = "y"
    end
    lines[1], lines[151] = "$$", "$$"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    local indexed = detect.scan(buf)
    vim.api.nvim_buf_set_lines(buf, 10, 10, false, inserted)
    local updated = detect.update(indexed, buf, 10, 9, 109)
    assert.are.same(detect.scan(buf), updated)
    assert.are.equal(250, updated[1].end_row)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("does not extend a local rescan through adjacent equations", function()
    local buf = vim.api.nvim_create_buf(false, true)
    local lines = {}
    for index = 1, 1000 do
      lines[index] = index % 2 == 0 and "$$x$$" or "paragraph"
    end
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    local indexed = detect.scan(buf)
    vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "edited" })
    local previous_scan = detect.scan_range
    local last_row
    detect.scan_range = function(buffer, first, last)
      last_row = last
      return previous_scan(buffer, first, last)
    end
    local ok, updated = pcall(detect.update, indexed, buf, 0, 0, 0)
    detect.scan_range = previous_scan
    assert.is_true(ok)
    assert.is_true(last_row <= 52)
    assert.are.same(detect.scan(buf), updated)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("finds bracket display math blocks", function()
    local buf = vim.api.nvim_create_buf(true, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "\\[",
      "\\frac{1}{2}",
      "\\]",
    })

    local equations = detect.scan(buf)
    assert.are.equal(1, #equations)
    assert.are.equal(0, equations[1].start_row)
    assert.are.equal(2, equations[1].end_row)
    assert.are.equal("\\frac{1}{2}", equations[1].text)
    assert.are.equal("display", equations[1].kind)
    assert.are.equal("\\[", equations[1].delimiter)
  end)

  it("finds single-line bracket display math blocks", function()
    local buf = vim.api.nvim_create_buf(true, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "\\[ x + y \\]",
    })

    local equations = detect.scan(buf)
    assert.are.equal(1, #equations)
    assert.are.equal("x + y", equations[1].text)
    assert.are.equal("\\[", equations[1].delimiter)
  end)

  it("ignores display math inside fenced code blocks", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "```",
      "$$",
      "x^2",
      "$$",
      "\\[ y \\]",
      "```",
      "$$ z $$",
    })

    local equations = detect.scan(buf)
    assert.are.equal(1, #equations)
    assert.are.equal("z", equations[1].text)
  end)

  it("keeps shorter matching markers inside longer fenced code blocks", function()
    local buf = vim.api.nvim_create_buf(true, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "````",
      "```",
      "$$ hidden $$",
      "```",
      "````",
      "$$ visible $$",
    })

    local equations = detect.scan(buf)

    assert.are.equal(1, #equations)
    assert.are.equal("visible", equations[1].text)
  end)

  it("ignores display and inline math inside YAML frontmatter", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "---",
      "title: $not_inline$",
      "equation: $$ not_display $$",
      "bracket: \\[ not_display \\]",
      "---",
      "real $inline$",
      "$$ real $$",
    })

    local equations = detect.scan(buf)
    local inline = detect.inline(buf)

    assert.are.equal(1, #equations)
    assert.are.equal("real", equations[1].text)
    assert.are.equal(1, #inline)
    assert.are.equal("inline", inline[1].text)
  end)

  it("finds display math inside blockquotes and Obsidian callouts", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "> [!NOTE]",
      "> $$",
      "> x^2 + y^2",
      "> $$",
      "> \\[",
      "> z^2",
      "> \\]",
    })

    local equations = detect.scan(buf)

    assert.are.equal(2, #equations)
    assert.are.equal("x^2 + y^2", equations[1].text)
    assert.are.equal("z^2", equations[2].text)
    assert.is_true(equations[1].quoted)
    assert.is_true(equations[2].quoted)
  end)

  it("keeps single-line quoted equations normalized and marked as quoted", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "> $$ x^2 $$" })
    local equations = detect.scan(buf)
    vim.api.nvim_buf_delete(buf, { force = true })
    assert.are.equal(1, #equations)
    assert.are.equal("x^2", equations[1].text)
    assert.is_true(equations[1].quoted)
  end)

  it("marks regular display math as unquoted", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "$$",
      "x^2",
      "$$",
    })

    local equations = detect.scan(buf)

    assert.are.equal(1, #equations)
    assert.is_false(equations[1].quoted)
  end)

  it("does not promote inline math in tables or lists to display math", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "| value | math |",
      "| --- | --- |",
      "| one | $x + y$ |",
      "- list item with $a^2$",
    })

    local equations = detect.scan(buf)
    local inline = detect.inline(buf)

    assert.are.equal(0, #equations)
    assert.are.equal(2, #inline)
    assert.is_true(inline[1].in_table)
    assert.is_false(inline[2].in_table)
  end)

  it("ignores math inside Obsidian comments", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "%%",
      "hidden $inline$",
      "$$ hidden $$",
      "%%",
      "visible $inline$",
      "$$ visible $$",
    })

    local equations = detect.scan(buf)
    local inline = detect.inline(buf)

    assert.are.equal(1, #equations)
    assert.are.equal("visible", equations[1].text)
    assert.are.equal(1, #inline)
    assert.are.equal("inline", inline[1].text)
  end)

  it("ignores math inside indented code blocks", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "    $hidden$",
      "    $$ hidden $$",
      "visible $inline$",
      "$$ visible $$",
    })

    local equations = detect.scan(buf)
    local inline = detect.inline(buf)

    assert.are.equal(1, #equations)
    assert.are.equal("visible", equations[1].text)
    assert.are.equal(1, #inline)
    assert.are.equal("inline", inline[1].text)
  end)

  it("finds display math inside nested blockquotes", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "> > $$",
      "> > nested",
      "> > $$",
    })

    local equations = detect.scan(buf)

    assert.are.equal(1, #equations)
    assert.are.equal("nested", equations[1].text)
  end)

  it("finds punctuation-adjacent inline math", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "Use ($x$), then $y$.",
    })

    local inline = detect.inline(buf)

    assert.are.equal(2, #inline)
    assert.are.equal("x", inline[1].text)
    assert.are.equal("y", inline[2].text)
  end)

  it("ignores unclosed display math blocks", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "before",
      "$$",
      "x^2",
      "after",
    })

    assert.are.equal(0, #detect.scan(buf))
  end)

  it("does not treat inline math as display math", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "before $x + y$ after",
    })

    local equations = detect.scan(buf)
    local inline = detect.inline(buf)

    assert.are.equal(0, #equations)
    assert.are.equal(1, #inline)
    assert.are.equal("x + y", inline[1].text)
    assert.are.equal(8, inline[1].content_start_col)
    assert.are.equal(13, inline[1].content_end_col)
  end)

  it("finds multiple inline math spans on one line", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "$a$ and $b$",
    })

    local inline = detect.inline(buf)
    assert.are.equal(2, #inline)
    assert.are.equal("a", inline[1].text)
    assert.are.equal("b", inline[2].text)
  end)

  it("finds parenthesized inline math spans", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "before \\(x + y\\) after",
    })

    local inline = detect.inline(buf)
    assert.are.equal(1, #inline)
    assert.are.equal("x + y", inline[1].text)
    assert.are.equal("\\(", inline[1].delimiter)
    assert.are.equal(7, inline[1].start_col)
    assert.are.equal(9, inline[1].content_start_col)
    assert.are.equal(14, inline[1].content_end_col)
    assert.are.equal(16, inline[1].end_col)
  end)

  it("ignores escaped dollars and inline code", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "escaped \\$x$ and code `$y$` but real $z$",
    })

    local inline = detect.inline(buf)
    assert.are.equal(1, #inline)
    assert.are.equal("z", inline[1].text)
  end)

  it("ignores escaped parenthesized inline math", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "escaped \\\\(x\\) but real \\(y\\)",
    })

    local inline = detect.inline(buf)
    assert.are.equal(1, #inline)
    assert.are.equal("y", inline[1].text)
  end)

  it("ignores inline math in multi-backtick code spans", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "code ``$x$ and \\(y\\)`` but real $z$",
    })

    local inline = detect.inline(buf)
    assert.are.equal(1, #inline)
    assert.are.equal("z", inline[1].text)
  end)

  it("ignores inline math in fenced code blocks", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "```",
      "$x$ and \\(y\\)",
      "```",
      "real $z$",
    })

    local inline = detect.inline(buf)
    assert.are.equal(1, #inline)
    assert.are.equal("z", inline[1].text)
  end)

  it("ignores currency-shaped dollar pairs", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "price is $5 and another is $6",
    })

    assert.are.equal(0, #detect.inline(buf))
  end)

  it("does not treat display dollars as inline math", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "$$x$$",
    })

    assert.are.equal(0, #detect.inline(buf))
    assert.are.equal(1, #detect.scan(buf))
  end)

  it("scans multiple inline ranges with one full-buffer read", function()
    local buf = vim.api.nvim_create_buf(false, true)
    local lines = {}
    for index = 1, 200 do
      lines[index] = index % 50 == 0 and ("line $x_" .. index .. "$") or "plain text"
    end
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)

    local original_get_lines = vim.api.nvim_buf_get_lines
    local calls = 0
    vim.api.nvim_buf_get_lines = function(...)
      calls = calls + 1
      return original_get_lines(...)
    end

    local ok, items = pcall(detect.inline_ranges, buf, {
      { start_row = 0, end_row = 60 },
      { start_row = 100, end_row = 160 },
    })
    vim.api.nvim_buf_get_lines = original_get_lines

    assert.is_true(ok)
    assert.are.equal(2, #items)
    assert.are.equal(1, calls)
  end)

  it("scans display math only inside requested ranges", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "$$ ignored $$",
      "markdown start",
      "$$",
      "visible",
      "$$",
      "markdown end",
      "$$ ignored too $$",
    })

    local equations = detect.scan_ranges(buf, {
      { start_row = 1, end_row = 5 },
    })

    assert.are.equal(1, #equations)
    assert.are.equal("visible", equations[1].text)
    assert.are.equal(2, equations[1].start_row)
    assert.are.equal(4, equations[1].end_row)
  end)

  it("does not let display math cross requested range boundaries", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "markdown",
      "$$",
      "x^2",
      "code cell starts",
      "$$",
    })

    local equations = detect.scan_ranges(buf, {
      { start_row = 0, end_row = 2 },
    })

    assert.are.equal(0, #equations)
  end)

  it("scans multiple display ranges with one full-buffer read", function()
    local buf = vim.api.nvim_create_buf(false, true)
    local lines = {}
    for index = 1, 120 do
      lines[index] = "plain"
    end
    lines[10] = "$$ one $$"
    lines[80] = "$$ two $$"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)

    local original_get_lines = vim.api.nvim_buf_get_lines
    local calls = 0
    vim.api.nvim_buf_get_lines = function(...)
      calls = calls + 1
      return original_get_lines(...)
    end

    local ok, equations = pcall(detect.scan_ranges, buf, {
      { start_row = 0, end_row = 20 },
      { start_row = 70, end_row = 90 },
    })
    vim.api.nvim_buf_get_lines = original_get_lines

    assert.is_true(ok)
    assert.are.equal(2, #equations)
    assert.are.equal(1, calls)
  end)
end)

describe("render_latex.integrations.jupynvim", function()
  it("extracts Markdown cell ranges from a jupynvim buffer", function()
    local previous = package.loaded["jupynvim.notebook"]
    local sep = "# %%[jupynvim:cell-sep]"
    package.loaded["jupynvim.notebook"] = {
      CELL_SEP = sep,
      get = function()
        return {
          cells = {
            { cell_type = "code" },
            { cell_type = "markdown" },
            { cell_type = "code" },
            { cell_type = "markdown" },
          },
        }
      end,
    }

    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "print('code')",
      sep,
      "# markdown",
      "$$ visible $$",
      sep,
      "$$ hidden $$",
      sep,
      "more markdown",
    })

    local ranges = require("render_latex.integrations.jupynvim").markdown_ranges(buf)
    package.loaded["jupynvim.notebook"] = previous

    assert.are.equal(2, #ranges)
    assert.are.equal(2, ranges[1].start_row)
    assert.are.equal(3, ranges[1].end_row)
    assert.are.equal(7, ranges[2].start_row)
    assert.are.equal(7, ranges[2].end_row)
  end)

  it("is safe when jupynvim is unavailable", function()
    local previous = package.loaded["jupynvim.notebook"]
    package.loaded["jupynvim.notebook"] = nil

    local buf = vim.api.nvim_create_buf(false, true)
    local jupynvim = require("render_latex.integrations.jupynvim")

    assert.is_nil(jupynvim.notebook(buf))
    assert.are.equal(0, #jupynvim.markdown_ranges(buf))
    assert.is_nil(jupynvim.status(buf).range_valid)

    package.loaded["jupynvim.notebook"] = previous
  end)

  it("reports jupynvim loaded when status requires the notebook module", function()
    local previous = package.loaded["jupynvim.notebook"]
    local sep = "# %%[jupynvim:cell-sep]"
    package.loaded["jupynvim.notebook"] = {
      CELL_SEP = sep,
      get = function()
        return {
          cells = {
            { cell_type = "markdown" },
          },
        }
      end,
    }

    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "# markdown" })

    local status = require("render_latex.integrations.jupynvim").status(buf)
    package.loaded["jupynvim.notebook"] = previous

    assert.is_true(status.loaded)
    assert.is_true(status.notebook)
    assert.is_true(status.range_valid)
  end)

  it("returns no ranges when jupynvim cell state and separators disagree", function()
    local previous = package.loaded["jupynvim.notebook"]
    local sep = "# %%[jupynvim:cell-sep]"
    package.loaded["jupynvim.notebook"] = {
      CELL_SEP = sep,
      get = function()
        return {
          cells = {
            { cell_type = "markdown" },
          },
        }
      end,
    }

    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "# markdown",
      sep,
      "print('extra cell')",
    })

    local ranges = require("render_latex.integrations.jupynvim").markdown_ranges(buf)
    package.loaded["jupynvim.notebook"] = previous

    assert.are.equal(0, #ranges)
  end)

  it("reports jupynvim cell range diagnostics", function()
    local previous = package.loaded["jupynvim.notebook"]
    local sep = "# %%[jupynvim:cell-sep]"
    package.loaded["jupynvim.notebook"] = {
      CELL_SEP = sep,
      get = function()
        return {
          cells = {
            { cell_type = "markdown" },
          },
        }
      end,
    }

    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "# markdown",
      sep,
      "print('extra cell')",
    })

    local status = require("render_latex.integrations.jupynvim").status(buf)
    package.loaded["jupynvim.notebook"] = previous

    assert.is_true(status.enabled)
    assert.are.equal(1, status.cell_count)
    assert.are.equal(2, status.segment_count)
    assert.is_false(status.range_valid)
    assert.is_truthy(status.range_warning)
  end)

  it("computes jupynvim image bounds from the text area", function()
    local winid = vim.api.nvim_get_current_win()
    local buf = vim.api.nvim_get_current_buf()
    local previous_number = vim.wo[winid].number
    local previous_relativenumber = vim.wo[winid].relativenumber
    local previous_signcolumn = vim.wo[winid].signcolumn
    local previous_foldcolumn = vim.wo[winid].foldcolumn

    vim.wo[winid].number = true
    vim.wo[winid].relativenumber = false
    vim.wo[winid].signcolumn = "yes:1"
    vim.wo[winid].foldcolumn = "1"

    local bounds = require("render_latex.integrations.jupynvim").image_bounds(
      buf,
      winid,
      { width = 100 },
      { col = 5 }
    )

    vim.wo[winid].number = previous_number
    vim.wo[winid].relativenumber = previous_relativenumber
    vim.wo[winid].signcolumn = previous_signcolumn
    vim.wo[winid].foldcolumn = previous_foldcolumn

    assert.are.equal(7, bounds.start_col)
    assert.are.equal(89, bounds.width)
  end)

  it("tracks jupynvim cell type revisions", function()
    local previous = package.loaded["jupynvim.notebook"]
    local cell_type = "markdown"
    local sep = "# %%[jupynvim:cell-sep]"
    package.loaded["jupynvim.notebook"] = {
      CELL_SEP = sep,
      get = function()
        return {
          cells = {
            { cell_type = cell_type },
          },
        }
      end,
    }

    local buf = vim.api.nvim_create_buf(false, true)
    local first = require("render_latex.integrations.jupynvim").revision(buf)
    cell_type = "code"
    local second = require("render_latex.integrations.jupynvim").revision(buf)
    package.loaded["jupynvim.notebook"] = previous

    assert.not_equal(first, second)
  end)

  it("uses jupynvim Markdown cells as an experimental display source", function()
    local previous = package.loaded["jupynvim.notebook"]
    local sep = "# %%[jupynvim:cell-sep]"
    package.loaded["jupynvim.notebook"] = {
      CELL_SEP = sep,
      get = function()
        return {
          cells = {
            { cell_type = "markdown" },
            { cell_type = "code" },
          },
        }
      end,
    }

    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].filetype = "python"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "$$ visible $$",
      sep,
      "$$ hidden $$",
    })

    local status = sources.status(buf)
    local context = sources.render_context(buf)
    local equations = sources.display_equations(buf)
    local inline = sources.inline_ranges(buf, { { start_row = 0, end_row = 0 } })
    package.loaded["jupynvim.notebook"] = previous

    assert.are.equal("jupynvim", status.active)
    assert.is_true(status.experimental)
    assert.is_true(context.suppress_default_equation_labels)
    assert.is_true(context.clear_source_line_background)
    assert.is_true(context.hide_focused_equation)
    assert.are.equal(1, #equations)
    assert.are.equal("visible", equations[1].text)
    assert.are.equal(0, #inline)
  end)

  it("can disable the built-in jupynvim source", function()
    local previous = package.loaded["jupynvim.notebook"]
    local sep = "# %%[jupynvim:cell-sep]"
    package.loaded["jupynvim.notebook"] = {
      CELL_SEP = sep,
      get = function()
        return {
          cells = {
            { cell_type = "markdown" },
          },
        }
      end,
    }

    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].filetype = "python"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$ visible $$" })

    config.setup({ integrations = { jupynvim = { enabled = false } } })
    local source_status = sources.status(buf)
    local jupynvim_status = require("render_latex.integrations.jupynvim").status(buf)
    package.loaded["jupynvim.notebook"] = previous
    config.setup()

    assert.is_nil(source_status.active)
    assert.is_false(jupynvim_status.enabled)
    assert.is_nil(jupynvim_status.range_valid)
  end)

  it("guards invalid custom display equation returns", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.b[buf].render_latex_invalid_display_source = true
    sources.register({
      name = "invalid-display-test",
      attach = function(target)
        return target == buf and vim.b[target].render_latex_invalid_display_source == true
      end,
      display_equations = function()
        return false
      end,
    })

    local equations = sources.display_equations(buf)
    vim.b[buf].render_latex_invalid_display_source = false

    assert.are.equal(0, #equations)
  end)

  it("guards invalid custom inline range returns", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.b[buf].render_latex_invalid_inline_source = true
    sources.register({
      name = "invalid-inline-test",
      attach = function(target)
        return target == buf and vim.b[target].render_latex_invalid_inline_source == true
      end,
      inline_ranges = function()
        return false
      end,
    })

    local inline = sources.inline_ranges(buf, { { start_row = 0, end_row = 0 } })
    vim.b[buf].render_latex_invalid_inline_source = false

    assert.are.equal(0, #inline)
  end)
end)

describe("render_latex.annotations", function()
  it("conceals inline math delimiters by default", function()
    config.setup({ render_modes = { vim.api.nvim_get_mode().mode } })
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "before $xy$ after" })
    local ns = vim.api.nvim_create_namespace("render-latex-test-conceal")
    local state = { inline_marks = {} }

    annotations.render_inline_fallback(buf, ns, state)
    local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })

    assert.are.equal(3, #marks)
    assert.are.equal("", marks[1][4].conceal)
    assert.are.equal("@markup.math", marks[2][4].hl_group)
    assert.are.equal("", marks[3][4].conceal)
  end)

  it("conceals common inline math symbols", function()
    config.setup({ render_modes = { vim.api.nvim_get_mode().mode } })
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { [[Euler $e^{i\pi} + 1 \leq 0, x \in A$]] })
    local ns = vim.api.nvim_create_namespace("render-latex-test-symbols")
    local state = { inline_marks = {} }

    annotations.render_inline_fallback(buf, ns, state)
    local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
    local conceals = {}
    for _, mark in ipairs(marks) do
      if mark[4].conceal ~= nil then
        conceals[mark[4].conceal] = true
      end
    end

    assert.is_true(conceals[""])
    assert.is_true(conceals["π"])
    assert.is_true(conceals["≤"])
    assert.is_true(conceals["∈"])
  end)

  it("pads concealed inline math inside markdown tables", function()
    config.setup({ render_modes = { vim.api.nvim_get_mode().mode } })
    local raw_row = [[| row | $x \in A$ |]]
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "| Item | Math |",
      "| --- | --- |",
      raw_row,
    })
    local ns = vim.api.nvim_create_namespace("render-latex-test-table-padding")
    local state = { inline_marks = {} }

    annotations.render_inline_fallback(buf, ns, state)
    local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
    local padding = nil
    local conceals = {}
    for _, mark in ipairs(marks) do
      if mark[4].virt_text_pos == "inline" then
        padding = mark
      end
      if mark[4].conceal ~= nil then
        conceals[mark[4].conceal] = true
      end
    end

    assert.is_truthy(padding)
    assert.are.equal(2, padding[2])
    assert.are.equal(4, vim.fn.strdisplaywidth(padding[4].virt_text[1][1]))
    assert.are.equal(
      vim.fn.strdisplaywidth(raw_row),
      vim.fn.strdisplaywidth("| row | x ∈ A" .. padding[4].virt_text[1][1] .. " |")
    )
    assert.is_true(conceals[""])
    assert.is_true(conceals["∈"])
  end)

  it("respects disabled inline symbols when padding table math", function()
    config.setup({ render = { inline_symbols = false } })
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "| Item | Math |",
      "| --- | --- |",
      [[| row | $x \in A$ |]],
    })
    local ns = vim.api.nvim_create_namespace("render-latex-test-table-padding-no-symbols")
    local state = { inline_marks = {} }

    annotations.render_inline_fallback(buf, ns, state)
    local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
    local padding = nil
    local symbol_conceals = 0
    for _, mark in ipairs(marks) do
      if mark[4].virt_text_pos == "inline" then
        padding = mark
      end
      if mark[4].conceal ~= nil and mark[4].conceal ~= "" then
        symbol_conceals = symbol_conceals + 1
      end
    end

    assert.is_truthy(padding)
    assert.are.equal(2, vim.fn.strdisplaywidth(padding[4].virt_text[1][1]))
    assert.are.equal(0, symbol_conceals)
  end)

  it("falls back from right-aligned equation labels when unsupported", function()
    local previous_supports_eol_right_align = compat.supports_eol_right_align
    compat.supports_eol_right_align = function()
      return false
    end
    config.setup({ render = { equation_labels = "right" } })
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$", "x", "$$" })
    local ns = vim.api.nvim_create_namespace("render-latex-test-label-fallback")
    local state = { labels = {}, label_layouts = {} }

    local ok, err = pcall(function()
      annotations.set_equation_label(buf, ns, state, { key = "eq", start_row = 0 }, 1)
    end)
    compat.supports_eol_right_align = previous_supports_eol_right_align
    config.setup()

    if not ok then
      error(err)
    end
    local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
    assert.are.equal(1, #marks)
    assert.are.equal("eol", marks[1][4].virt_text_pos)
    assert.are.same({ { "Eq. 1", "Comment" } }, marks[1][4].virt_text)
  end)

  it("conceals broader inline math symbols", function()
    config.setup()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      [[sets $x \notin A \subseteq B \Rightarrow \exists y \in B \land y \neq x$]],
    })
    local ns = vim.api.nvim_create_namespace("render-latex-test-broad-symbols")
    local state = { inline_marks = {} }

    annotations.render_inline_fallback(buf, ns, state)
    local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
    local conceals = {}
    for _, mark in ipairs(marks) do
      if mark[4].conceal ~= nil then
        conceals[mark[4].conceal] = true
      end
    end

    assert.is_true(conceals["∉"])
    assert.is_true(conceals["⊆"])
    assert.is_true(conceals["⇒"])
    assert.is_true(conceals["∃"])
    assert.is_true(conceals["∈"])
    assert.is_true(conceals["∧"])
    assert.is_true(conceals["≠"])
  end)

  it("conceals full inline symbol command ranges", function()
    config.setup()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { [[Euler $e^{i\pi} + 1 \leq 0$]] })
    local ns = vim.api.nvim_create_namespace("render-latex-test-symbol-ranges")
    local state = { inline_marks = {} }

    annotations.render_inline_fallback(buf, ns, state)
    local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
    local pi_mark = nil
    local leq_mark = nil
    for _, mark in ipairs(marks) do
      if mark[4].conceal == "π" then
        pi_mark = mark
      elseif mark[4].conceal == "≤" then
        leq_mark = mark
      end
    end

    assert.is_truthy(pi_mark)
    assert.are.equal(11, pi_mark[3])
    assert.are.equal(14, pi_mark[4].end_col)
    assert.are.equal(
      [[\pi]],
      vim.api.nvim_buf_get_text(buf, 0, pi_mark[3], 0, pi_mark[4].end_col, {})[1]
    )

    assert.is_truthy(leq_mark)
    assert.are.equal(
      [[\leq]],
      vim.api.nvim_buf_get_text(buf, 0, leq_mark[3], 0, leq_mark[4].end_col, {})[1]
    )
  end)

  it("conceals simple inline math superscripts and subscripts", function()
    config.setup()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { [[formula $x^2_i + y^{3}$]] })
    local ns = vim.api.nvim_create_namespace("render-latex-test-scripts")
    local state = { inline_marks = {} }

    annotations.render_inline_fallback(buf, ns, state)
    local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
    local conceals = {}
    for _, mark in ipairs(marks) do
      if mark[4].conceal ~= nil then
        conceals[mark[4].conceal] = true
      end
    end

    assert.is_true(conceals["²"])
    assert.is_true(conceals["ᵢ"])
    assert.is_true(conceals["³"])
  end)

  it("can disable inline math symbol conceals", function()
    config.setup({ render = { inline_symbols = false } })
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { [[Euler $e^{i\pi}$]] })
    local ns = vim.api.nvim_create_namespace("render-latex-test-symbols-disabled")
    local state = { inline_marks = {} }

    annotations.render_inline_fallback(buf, ns, state)
    local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
    local symbol_conceals = 0
    for _, mark in ipairs(marks) do
      if mark[4].conceal ~= nil and mark[4].conceal ~= "" then
        symbol_conceals = symbol_conceals + 1
      end
    end

    assert.are.equal(0, symbol_conceals)
  end)

  it("can highlight inline math without concealing delimiters", function()
    config.setup({ render = { inline = "highlight" } })
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "before $x$ after" })
    local ns = vim.api.nvim_create_namespace("render-latex-test-highlight")
    local state = { inline_marks = {} }

    annotations.render_inline_fallback(buf, ns, state)
    local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })

    assert.are.equal(1, #marks)
    assert.are.equal("@markup.math", marks[1][4].hl_group)
    assert.are.equal(7, marks[1][3])
    assert.are.equal(10, marks[1][4].end_col)
  end)

  it("can highlight only inline math content", function()
    config.setup({ render = { inline = "content" } })
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "before $x$ after" })
    local ns = vim.api.nvim_create_namespace("render-latex-test-content")
    local state = { inline_marks = {} }

    annotations.render_inline_fallback(buf, ns, state)
    local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })

    assert.are.equal(1, #marks)
    assert.are.equal("@markup.math", marks[1][4].hl_group)
    assert.are.equal(8, marks[1][3])
    assert.are.equal(9, marks[1][4].end_col)
  end)

  it("conceals parenthesized inline math delimiters", function()
    config.setup()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "before \\(x\\) after" })
    local ns = vim.api.nvim_create_namespace("render-latex-test-paren-conceal")
    local state = { inline_marks = {} }

    annotations.render_inline_fallback(buf, ns, state)
    local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })

    assert.are.equal(3, #marks)
    assert.are.equal(7, marks[1][3])
    assert.are.equal(9, marks[1][4].end_col)
    assert.are.equal("@markup.math", marks[2][4].hl_group)
    assert.are.equal(9, marks[2][3])
    assert.are.equal(10, marks[2][4].end_col)
    assert.are.equal(10, marks[3][3])
    assert.are.equal(12, marks[3][4].end_col)
  end)

  it("reveals inline math delimiters under the cursor", function()
    config.setup()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { [[before $\pi$ after]] })
    vim.api.nvim_win_set_cursor(0, { 1, 8 })
    local ns = vim.api.nvim_create_namespace("render-latex-test-reveal")
    local state = { inline_marks = {} }

    annotations.render_inline_fallback(buf, ns, state)
    local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })

    assert.are.equal(1, #marks)
    assert.are.equal("@markup.math", marks[1][4].hl_group)
    assert.are.equal(nil, marks[1][4].conceal)
    assert.are.equal(7, marks[1][3])
    assert.are.equal(12, marks[1][4].end_col)
  end)

  it("can disable inline math fallback marks", function()
    config.setup({ render = { inline = false } })
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "before $x$ after" })
    local ns = vim.api.nvim_create_namespace("render-latex-test-disabled")
    local state = { inline_marks = {} }

    annotations.render_inline_fallback(buf, ns, state)
    local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })

    assert.are.equal(0, #marks)
  end)
end)

describe("render_latex.config", function()
  it("rejects invalid nested enum values", function()
    assert.has.errors(function()
      config.setup({ render = { inline = "image" } })
    end)
    assert.has.errors(function()
      config.setup({ image = { backend = "sixel" } })
    end)
    config.setup()
  end)

  it("rejects invalid nested numeric values", function()
    assert.has.errors(function()
      config.setup({ image = { cell_width_px = 0 } })
    end)
    assert.has.errors(function()
      config.setup({ render = { scale = -1 } })
    end)
    config.setup()
  end)

  it("rejects invalid nested boolean values", function()
    assert.has.errors(function()
      config.setup({ render = { hide_on_cmdline = "yes" } })
    end)
    config.setup()
  end)

  it("accepts integration options", function()
    config.setup({ integrations = { jupynvim = { enabled = false } } })

    assert.is_false(config.integrations.jupynvim.enabled)

    config.setup()
  end)

  it("accepts install options", function()
    config.setup({ install = { auto = false, repository = "techwizrd/render-latex.nvim" } })

    assert.is_false(config.install.auto)
    assert.are.equal("techwizrd/render-latex.nvim", config.install.repository)
  end)

  it("tracks explicitly configured nested options", function()
    config.setup({ render = { equation_labels = false } })

    assert.is_true(config.is_explicit("render"))
    assert.is_true(config.is_explicit("render.equation_labels"))
    assert.is_false(config.is_explicit("render.inline"))

    config.setup()
    assert.is_false(config.is_explicit("render.equation_labels"))
  end)
end)

describe("render_latex.install", function()
  local previous_system
  local previous_echo
  local previous_executable
  local previous_mkdir
  local previous_delete
  local previous_rename
  local previous_os_uname

  before_each(function()
    previous_system = vim.system
    previous_echo = vim.api.nvim_echo
    previous_executable = vim.fn.executable
    previous_mkdir = vim.fn.mkdir
    previous_delete = vim.fn.delete
    previous_rename = vim.uv.fs_rename
    previous_os_uname = vim.uv.os_uname
    install.reset_for_tests()
    config.setup()
  end)

  after_each(function()
    vim.system = previous_system
    vim.api.nvim_echo = previous_echo
    vim.fn.executable = previous_executable
    vim.fn.mkdir = previous_mkdir
    vim.fn.delete = previous_delete
    vim.uv.fs_rename = previous_rename
    vim.uv.os_uname = previous_os_uname
    install.reset_for_tests()
    config.setup()
  end)

  it("normalizes supported platform names", function()
    assert.are.equal("linux-x64", install._system_key_from_uname("Linux", "x86_64"))
    assert.are.equal("linux-arm64", install._system_key_from_uname("Linux", "aarch64"))
    assert.are.equal("macos-x64", install._system_key_from_uname("Darwin", "x86_64"))
    assert.are.equal("macos-arm64", install._system_key_from_uname("Darwin", "arm64"))
    assert.are.equal("windows-x64", install._system_key_from_uname("Windows_NT", "AMD64"))
    assert.are.equal("windows-arm64", install._system_key_from_uname("Windows_NT", "ARM64"))
    assert.is_nil(install._system_key_from_uname("Plan9", "x86_64"))
  end)

  it("builds release asset URLs", function()
    config.setup({ install = { repository = "techwizrd/render-latex.nvim", version = "v1.2.3" } })
    local url = install.asset_url()

    if url ~= nil then
      assert.matches(
        "https://github%.com/techwizrd/render%-latex%.nvim/releases/download/v1%.2%.3/render%-latex%-worker%-",
        url
      )
    end
  end)

  it("builds the worker asynchronously with native progress updates", function()
    local progress = {}
    local on_exit
    local ready_path, ready_operation
    local callback_path, callback_err

    vim.api.nvim_echo = function(chunks, _, opts)
      progress[#progress + 1] = { text = chunks[1][1], opts = vim.deepcopy(opts) }
      return opts.id or #progress
    end
    vim.system = function(command, opts, callback)
      assert.are.same(
        { "cargo", "build", "--locked", "--release", "--package", "render-latex-worker" },
        command
      )
      assert.are.equal(vim.fs.normalize(util.root()), vim.fs.normalize(opts.cwd))
      on_exit = callback
      return {}
    end
    install.on_worker_ready(function(path, operation)
      ready_path = path
      ready_operation = operation
    end)

    install.build_worker(true, function(path, err)
      callback_path = path
      callback_err = err
    end)

    assert.is_true(install.status().building)
    assert.are.equal("running", progress[1].opts.status)
    assert.are.equal("render-latex worker build", progress[1].opts.title)

    on_exit({ code = 0, stderr = "" })

    vim.wait(100, function()
      return callback_path ~= nil or callback_err ~= nil
    end)

    assert.are.equal(install.local_worker_path(), callback_path)
    assert.is_nil(callback_err)
    assert.are.equal(install.local_worker_path(), ready_path)
    assert.are.equal("build", ready_operation)
    assert.is_false(install.status().building)
    assert.are.equal("success", progress[#progress].opts.status)
    assert.are.equal("Built render-latex worker", progress[#progress].text)
  end)

  it("records async build failures and does not notify readiness", function()
    local progress = {}
    local on_exit
    local ready_called = false
    local callback_path, callback_err

    vim.api.nvim_echo = function(chunks, _, opts)
      progress[#progress + 1] = { text = chunks[1][1], opts = vim.deepcopy(opts) }
      return opts.id or #progress
    end
    vim.system = function(_, _, callback)
      on_exit = callback
      return {}
    end
    install.on_worker_ready(function()
      ready_called = true
    end)

    install.build_worker(true, function(path, err)
      callback_path = path
      callback_err = err
    end)
    on_exit({ code = 1, stderr = "cargo failed" })

    vim.wait(100, function()
      return callback_err ~= nil
    end)

    assert.is_nil(callback_path)
    assert.are.equal("cargo failed", callback_err)
    assert.is_false(ready_called)
    assert.is_false(install.status().building)
    assert.are.equal("cargo failed", install.status().build_error)
    assert.are.equal("error", progress[#progress].opts.status)
  end)

  it("notifies shared readiness listeners after install succeeds", function()
    local progress = {}
    local on_exit
    local callback_path, callback_err
    local ready_path, ready_operation

    vim.api.nvim_echo = function(chunks, _, opts)
      progress[#progress + 1] = { text = chunks[1][1], opts = vim.deepcopy(opts) }
      return opts.id or #progress
    end
    vim.fn.executable = function(name)
      if name == "curl" then
        return 1
      end
      return 0
    end
    vim.fn.mkdir = function() end
    vim.fn.delete = function() end
    vim.uv.fs_rename = function()
      return true
    end
    vim.system = function(command, _, callback)
      assert.are.equal("curl", command[1])
      on_exit = callback
      return {}
    end
    install.on_worker_ready(function(path, operation)
      ready_path = path
      ready_operation = operation
    end)

    install.install_worker(true, function(path, err)
      callback_path = path
      callback_err = err
    end)

    assert.is_true(install.status().installing)
    assert.are.equal("running", progress[1].opts.status)

    on_exit({ code = 0, stderr = "" })

    vim.wait(100, function()
      return callback_path ~= nil or callback_err ~= nil
    end)

    assert.are.equal(install.managed_worker_path(), callback_path)
    assert.is_nil(callback_err)
    assert.are.equal(install.managed_worker_path(), ready_path)
    assert.are.equal("install", ready_operation)
    assert.is_false(install.status().installing)
    assert.are.equal("success", progress[#progress].opts.status)
  end)

  it("falls back to unreleased for missing latest Linux ARM64 assets", function()
    local commands = {}
    local callbacks = {}
    local callback_path, callback_err

    config.setup({ install = { repository = "techwizrd/render-latex.nvim", version = "latest" } })
    vim.uv.os_uname = function()
      return { sysname = "Linux", machine = "aarch64" }
    end
    vim.fn.executable = function(name)
      return name == "curl" and 1 or 0
    end
    vim.fn.mkdir = function() end
    vim.fn.delete = function() end
    vim.uv.fs_rename = function()
      return true
    end
    vim.system = function(command, _, callback)
      commands[#commands + 1] = command
      callbacks[#callbacks + 1] = callback
      return {}
    end

    install.install_worker(false, function(path, err)
      callback_path = path
      callback_err = err
    end)

    assert.matches("/releases/latest/download/render%-latex%-worker%-linux%-arm64$", commands[1][7])
    callbacks[1]({ code = 22, stderr = "404" })

    vim.wait(100, function()
      return #commands == 2
    end)

    assert.matches(
      "/releases/download/unreleased/render%-latex%-worker%-linux%-arm64$",
      commands[2][7]
    )
    callbacks[2]({ code = 0, stderr = "" })

    vim.wait(100, function()
      return callback_path ~= nil or callback_err ~= nil
    end)

    assert.are.equal(install.managed_worker_path(), callback_path)
    assert.is_nil(callback_err)
    assert.is_false(install.status().installing)
  end)

  it("does not fall back to unreleased for pinned Linux ARM64 installs", function()
    local commands = {}
    local callbacks = {}
    local callback_path, callback_err

    config.setup({ install = { repository = "techwizrd/render-latex.nvim", version = "v1.2.3" } })
    vim.uv.os_uname = function()
      return { sysname = "Linux", machine = "aarch64" }
    end
    vim.fn.executable = function(name)
      return name == "curl" and 1 or 0
    end
    vim.fn.mkdir = function() end
    vim.fn.delete = function() end
    vim.system = function(command, _, callback)
      commands[#commands + 1] = command
      callbacks[#callbacks + 1] = callback
      return {}
    end

    install.install_worker(false, function(path, err)
      callback_path = path
      callback_err = err
    end)

    assert.matches(
      "/releases/download/v1%.2%.3/render%-latex%-worker%-linux%-arm64$",
      commands[1][7]
    )
    callbacks[1]({ code = 22, stderr = "404" })

    vim.wait(100, function()
      return callback_err ~= nil
    end)

    assert.are.equal(1, #commands)
    assert.is_nil(callback_path)
    assert.matches("failed to download render%-latex worker", callback_err)
    assert.is_false(install.status().installing)
  end)

  it("falls back to unreleased for latest Windows ARM64 installs", function()
    local commands = {}
    local callbacks = {}
    local callback_path, callback_err

    config.setup({ install = { repository = "techwizrd/render-latex.nvim", version = "latest" } })
    vim.uv.os_uname = function()
      return { sysname = "Windows_NT", machine = "ARM64" }
    end
    vim.fn.executable = function(name)
      return name == "curl" and 1 or 0
    end
    vim.fn.mkdir = function() end
    vim.fn.delete = function() end
    vim.uv.fs_rename = function()
      return true
    end
    vim.system = function(command, _, callback)
      commands[#commands + 1] = command
      callbacks[#callbacks + 1] = callback
      return {}
    end

    install.install_worker(false, function(path, err)
      callback_path = path
      callback_err = err
    end)

    assert.matches(
      "/releases/latest/download/render%-latex%-worker%-windows%-arm64%.exe$",
      commands[1][7]
    )
    callbacks[1]({ code = 22, stderr = "404" })

    vim.wait(100, function()
      return #commands == 2
    end)

    assert.matches(
      "/releases/download/unreleased/render%-latex%-worker%-windows%-arm64%.exe$",
      commands[2][7]
    )
    callbacks[2]({ code = 0, stderr = "" })

    vim.wait(100, function()
      return callback_path ~= nil or callback_err ~= nil
    end)

    assert.are.equal(install.managed_worker_path(), callback_path)
    assert.is_nil(callback_err)
    assert.is_false(install.status().installing)
  end)
end)

describe("render_latex.setup", function()
  it("preserves user options when the plugin entrypoint loads", function()
    render_latex.setup({ install = { auto = false }, render = { inline = "highlight" } })

    dofile("plugin/render_latex.lua")

    local auto = config.install.auto
    local inline = config.render.inline
    render_latex.setup({ install = { auto = false } })

    assert.is_false(auto)
    assert.are.equal("highlight", inline)
  end)

  it("defers automatic install until user setup options are applied", function()
    local previous_ensure = install.ensure_installed_async
    local auto_values = {}

    install.ensure_installed_async = function()
      auto_values[#auto_values + 1] = config.install.auto
    end

    render_latex.setup()
    render_latex.setup({ install = { auto = false } })

    vim.wait(100, function()
      return #auto_values >= 2
    end)

    install.ensure_installed_async = previous_ensure

    assert.are.same({ false, false }, auto_values)
  end)

  it("can be called repeatedly without duplicating autocmds", function()
    render_latex.setup({ install = { auto = false }, render = { inline = "highlight" } })
    local first = #vim.api.nvim_get_autocmds({ group = config.augroup })

    render_latex.setup({ install = { auto = false }, render = { inline = "conceal" } })
    local second = #vim.api.nvim_get_autocmds({ group = config.augroup })

    assert.are.equal(first, second)
    assert.are.equal("conceal", config.render.inline)
  end)

  it("requeues all visible markdown buffers on ColorScheme", function()
    local previous_tabpage_list_wins = vim.api.nvim_tabpage_list_wins
    local previous_win_is_valid = vim.api.nvim_win_is_valid
    local previous_win_get_config = vim.api.nvim_win_get_config
    local previous_win_get_buf = vim.api.nvim_win_get_buf
    local previous_attach = renderer.attach
    local previous_queue = renderer.queue
    local previous_suppression = renderer.suppression_status
    local previous_set_suppressed = renderer.set_suppressed
    local previous_has_popup = ui.has_popup_or_floating_windows
    local previous_getcmdtype = vim.fn.getcmdtype
    local attached = {}
    local queued = {}

    renderer.attach = function(bufnr)
      attached[#attached + 1] = bufnr
    end
    renderer.queue = function(bufnr)
      queued[#queued + 1] = bufnr
    end
    renderer.suppression_status = function()
      return { cmdline = false, floating = false }
    end
    renderer.set_suppressed = function() end
    ui.has_popup_or_floating_windows = function()
      return false
    end
    vim.fn.getcmdtype = function()
      return ""
    end

    local left = vim.api.nvim_create_buf(false, true)
    local right = vim.api.nvim_create_buf(false, true)
    vim.bo[left].filetype = "markdown"
    vim.bo[right].filetype = "markdown"
    vim.api.nvim_tabpage_list_wins = function()
      return { 101, 202 }
    end
    vim.api.nvim_win_is_valid = function(winid)
      return winid == 101 or winid == 202
    end
    vim.api.nvim_win_get_config = function()
      return { relative = "" }
    end
    vim.api.nvim_win_get_buf = function(winid)
      return winid == 101 and left or right
    end

    render_latex.setup({ install = { auto = false } })
    attached = {}
    queued = {}

    vim.api.nvim_exec_autocmds("ColorScheme", {})

    vim.api.nvim_tabpage_list_wins = previous_tabpage_list_wins
    vim.api.nvim_win_is_valid = previous_win_is_valid
    vim.api.nvim_win_get_config = previous_win_get_config
    vim.api.nvim_win_get_buf = previous_win_get_buf
    renderer.attach = previous_attach
    renderer.queue = previous_queue
    renderer.suppression_status = previous_suppression
    renderer.set_suppressed = previous_set_suppressed
    ui.has_popup_or_floating_windows = previous_has_popup
    vim.fn.getcmdtype = previous_getcmdtype

    table.sort(attached)
    table.sort(queued)
    assert.are.same({ left, right }, attached)
    assert.are.same({ left, right }, queued)
  end)

  it("hides terminal images on context leave events", function()
    local previous_hide_visible = renderer.hide_visible
    local hide_count = 0

    renderer.hide_visible = function()
      hide_count = hide_count + 1
    end

    render_latex.setup({ install = { auto = false } })
    for _, event in ipairs({ "BufLeave", "TabLeave", "WinLeave" }) do
      vim.api.nvim_exec_autocmds(event, { modeline = false })
    end

    renderer.hide_visible = previous_hide_visible

    assert.are.equal(3, hide_count)
  end)

  it("keeps placeholder images when the terminal loses focus", function()
    local previous_clear_all = renderer.clear_all
    local previous_uses_placeholders = renderer.uses_placeholders
    local placeholders = true
    local cleared = {}

    renderer.clear_all = function()
      cleared[#cleared + 1] = placeholders
    end
    renderer.uses_placeholders = function()
      return placeholders
    end

    render_latex.setup({ install = { auto = false } })
    vim.api.nvim_exec_autocmds("FocusLost", { modeline = false })
    vim.api.nvim_exec_autocmds("VimSuspend", { modeline = false })
    placeholders = false
    vim.api.nvim_exec_autocmds("FocusLost", { modeline = false })

    renderer.clear_all = previous_clear_all
    renderer.uses_placeholders = previous_uses_placeholders

    assert.are.same({ true, false }, cleared)
  end)

  it("sends placeholder images again when a tmux client attaches", function()
    local tmux = require("render_latex.tmux")
    local previous_resend = renderer.resend_images
    local previous_uses_placeholders = renderer.uses_placeholders
    local previous_client_attached = tmux.client_attached
    local attached = false
    local resent = 0

    renderer.resend_images = function()
      resent = resent + 1
      return 0
    end
    renderer.uses_placeholders = function()
      return true
    end
    tmux.client_attached = function()
      return attached
    end

    render_latex.setup({ install = { auto = false } })
    vim.api.nvim_exec_autocmds("FocusGained", { modeline = false })
    vim.api.nvim_exec_autocmds("VimResized", { modeline = false })
    attached = true
    vim.api.nvim_exec_autocmds("VimResume", { modeline = false })
    vim.api.nvim_exec_autocmds("FocusGained", { modeline = false })
    vim.api.nvim_exec_autocmds("VimResized", { modeline = false })

    renderer.resend_images = previous_resend
    renderer.uses_placeholders = previous_uses_placeholders
    tmux.client_attached = previous_client_attached

    assert.are.equal(2, resent)
  end)

  it("tells when a client attaches to the pane's tmux session", function()
    local previous_system = vim.system
    local previous_executable = vim.fn.executable
    local previous_tmux, previous_pane = vim.env.TMUX, vim.env.TMUX_PANE
    local clients = "101\n"
    local commands = {}

    local tmux = require("render_latex.tmux")
    vim.env.TMUX = "/tmp/tmux-1000/default,1,0"
    vim.env.TMUX_PANE = "%3"
    vim.fn.executable = function()
      return 1
    end
    vim.system = function(cmd)
      commands[#commands + 1] = cmd
      return {
        wait = function()
          return { code = 0, stdout = clients, stderr = "" }
        end,
      }
    end

    -- The first call records the clients, whatever earlier tests left behind
    tmux.client_attached()
    local results = { tmux.client_attached() }
    clients = "101\n202\n"
    results[#results + 1] = tmux.client_attached()
    clients = "202\n"
    results[#results + 1] = tmux.client_attached()

    vim.system = previous_system
    vim.fn.executable = previous_executable
    vim.env.TMUX, vim.env.TMUX_PANE = previous_tmux, previous_pane

    assert.are.same({ false, true, false }, results)
    assert.are.same({ "tmux", "list-clients", "-F", "#{client_pid}", "-t", "%3" }, commands[1])
  end)

  it("hides terminal images on BufWinLeave", function()
    local previous_hide_visible = renderer.hide_visible
    local previous_detach_inactive_windows = renderer.detach_inactive_windows
    local hide_count = 0
    local detached_bufnr

    renderer.hide_visible = function()
      hide_count = hide_count + 1
    end
    renderer.detach_inactive_windows = function(bufnr)
      detached_bufnr = bufnr
    end

    local buf = vim.api.nvim_create_buf(false, true)
    render_latex.setup({ install = { auto = false } })
    vim.api.nvim_exec_autocmds("BufWinLeave", { buffer = buf, modeline = false })

    renderer.hide_visible = previous_hide_visible
    renderer.detach_inactive_windows = previous_detach_inactive_windows

    assert.are.equal(1, hide_count)
    assert.are.equal(buf, detached_bufnr)
  end)

  it("hides terminal images on WinClosed", function()
    local previous_hide_visible = renderer.hide_visible
    local previous_detach_winid = renderer.detach_winid
    local hide_count = 0
    local detached_winid

    renderer.hide_visible = function()
      hide_count = hide_count + 1
    end
    renderer.detach_winid = function(winid)
      detached_winid = winid
    end

    render_latex.setup({ install = { auto = false } })
    vim.api.nvim_exec_autocmds("WinClosed", { pattern = "42", modeline = false })

    renderer.hide_visible = previous_hide_visible
    renderer.detach_winid = previous_detach_winid

    assert.are.equal(1, hide_count)
    assert.are.equal(42, detached_winid)
  end)

  it("requeues visible markdown buffers on context enter events", function()
    local previous_tabpage_list_wins = vim.api.nvim_tabpage_list_wins
    local previous_win_is_valid = vim.api.nvim_win_is_valid
    local previous_win_get_config = vim.api.nvim_win_get_config
    local previous_win_get_buf = vim.api.nvim_win_get_buf
    local previous_attach = renderer.attach
    local previous_queue = renderer.queue
    local previous_suppression = renderer.suppression_status
    local previous_set_suppressed = renderer.set_suppressed
    local previous_has_popup = ui.has_popup_or_floating_windows
    local previous_getcmdtype = vim.fn.getcmdtype
    local attached = {}
    local queued = {}

    renderer.attach = function(bufnr)
      attached[#attached + 1] = bufnr
    end
    renderer.queue = function(bufnr)
      queued[#queued + 1] = bufnr
    end
    renderer.suppression_status = function()
      return { cmdline = false, floating = false }
    end
    renderer.set_suppressed = function() end
    ui.has_popup_or_floating_windows = function()
      return false
    end
    vim.fn.getcmdtype = function()
      return ""
    end

    local markdown = vim.api.nvim_create_buf(false, true)
    local text = vim.api.nvim_create_buf(false, true)
    vim.bo[markdown].filetype = "markdown"
    vim.bo[text].filetype = "text"
    vim.api.nvim_set_current_buf(markdown)
    vim.api.nvim_tabpage_list_wins = function()
      return { 101, 202 }
    end
    vim.api.nvim_win_is_valid = function(winid)
      return winid == 101 or winid == 202
    end
    vim.api.nvim_win_get_config = function()
      return { relative = "" }
    end
    vim.api.nvim_win_get_buf = function(winid)
      return winid == 101 and markdown or text
    end

    render_latex.setup({ install = { auto = false } })
    attached = {}
    queued = {}

    for _, event in ipairs({ "BufEnter", "BufWinEnter", "TabEnter", "WinEnter" }) do
      vim.api.nvim_exec_autocmds(event, { buffer = markdown, modeline = false })
    end

    vim.api.nvim_tabpage_list_wins = previous_tabpage_list_wins
    vim.api.nvim_win_is_valid = previous_win_is_valid
    vim.api.nvim_win_get_config = previous_win_get_config
    vim.api.nvim_win_get_buf = previous_win_get_buf
    renderer.attach = previous_attach
    renderer.queue = previous_queue
    renderer.suppression_status = previous_suppression
    renderer.set_suppressed = previous_set_suppressed
    ui.has_popup_or_floating_windows = previous_has_popup
    vim.fn.getcmdtype = previous_getcmdtype

    assert.are.same({ markdown, markdown, markdown, markdown }, attached)
    assert.are.same({ markdown, markdown, markdown, markdown }, queued)
  end)

  it("does not queue markdown buffers from inactive tabs", function()
    local previous_list_wins = vim.api.nvim_list_wins
    local previous_tabpage_list_wins = vim.api.nvim_tabpage_list_wins
    local previous_win_is_valid = vim.api.nvim_win_is_valid
    local previous_win_get_config = vim.api.nvim_win_get_config
    local previous_win_get_buf = vim.api.nvim_win_get_buf
    local previous_attach = renderer.attach
    local previous_queue = renderer.queue
    local previous_suppression = renderer.suppression_status
    local previous_set_suppressed = renderer.set_suppressed
    local previous_has_popup = ui.has_popup_or_floating_windows
    local previous_getcmdtype = vim.fn.getcmdtype
    local queued = {}

    renderer.attach = function() end
    renderer.queue = function(bufnr)
      queued[#queued + 1] = bufnr
    end
    renderer.suppression_status = function()
      return { cmdline = false, floating = false }
    end
    renderer.set_suppressed = function() end
    ui.has_popup_or_floating_windows = function()
      return false
    end
    vim.fn.getcmdtype = function()
      return ""
    end

    local current = vim.api.nvim_create_buf(false, true)
    local inactive = vim.api.nvim_create_buf(false, true)
    vim.bo[current].filetype = "text"
    vim.bo[inactive].filetype = "markdown"
    vim.api.nvim_set_current_buf(current)
    vim.api.nvim_list_wins = function()
      return { 101, 202 }
    end
    vim.api.nvim_tabpage_list_wins = function()
      return { 101 }
    end
    vim.api.nvim_win_is_valid = function(winid)
      return winid == 101 or winid == 202
    end
    vim.api.nvim_win_get_config = function()
      return { relative = "" }
    end
    vim.api.nvim_win_get_buf = function(winid)
      return winid == 101 and current or inactive
    end

    render_latex.setup({ install = { auto = false } })
    queued = {}

    vim.api.nvim_exec_autocmds("TabEnter", { buffer = current, modeline = false })

    vim.api.nvim_list_wins = previous_list_wins
    vim.api.nvim_tabpage_list_wins = previous_tabpage_list_wins
    vim.api.nvim_win_is_valid = previous_win_is_valid
    vim.api.nvim_win_get_config = previous_win_get_config
    vim.api.nvim_win_get_buf = previous_win_get_buf
    renderer.attach = previous_attach
    renderer.queue = previous_queue
    renderer.suppression_status = previous_suppression
    renderer.set_suppressed = previous_set_suppressed
    ui.has_popup_or_floating_windows = previous_has_popup
    vim.fn.getcmdtype = previous_getcmdtype

    assert.are.same({}, queued)
  end)

  it("uses the lightweight refresh path on WinScrolled", function()
    local previous_scroll = renderer.scroll
    local previous_queue = renderer.queue
    local previous_attach = renderer.attach
    local previous_suppression = renderer.suppression_status
    local previous_set_suppressed = renderer.set_suppressed
    local previous_has_popup = ui.has_popup_or_floating_windows
    local previous_getcmdtype = vim.fn.getcmdtype
    local scrolled = {}
    local queued = {}

    renderer.scroll = function(bufnr)
      scrolled[#scrolled + 1] = bufnr
    end
    renderer.queue = function(bufnr)
      queued[#queued + 1] = bufnr
    end
    renderer.attach = function() end
    renderer.suppression_status = function()
      return { cmdline = false, floating = false }
    end
    renderer.set_suppressed = function() end
    ui.has_popup_or_floating_windows = function()
      return false
    end
    vim.fn.getcmdtype = function()
      return ""
    end

    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buf)
    vim.bo[buf].filetype = "markdown"
    render_latex.setup({ install = { auto = false } })
    queued = {}

    vim.api.nvim_exec_autocmds("WinScrolled", { buffer = buf, modeline = false })

    renderer.scroll = previous_scroll
    renderer.queue = previous_queue
    renderer.attach = previous_attach
    renderer.suppression_status = previous_suppression
    renderer.set_suppressed = previous_set_suppressed
    ui.has_popup_or_floating_windows = previous_has_popup
    vim.fn.getcmdtype = previous_getcmdtype

    assert.are.same({ buf }, scrolled)
    assert.are.same({}, queued)
  end)

  it("queues visible buffers while floating windows are suppressed", function()
    local previous_queue = renderer.queue
    local previous_attach = renderer.attach
    local previous_suppression = renderer.suppression_status
    local previous_set_suppressed = renderer.set_suppressed
    local previous_has_popup = ui.has_popup_or_floating_windows
    local previous_getcmdtype = vim.fn.getcmdtype
    local queued = {}

    renderer.queue = function(bufnr)
      queued[#queued + 1] = bufnr
    end
    renderer.attach = function() end
    renderer.suppression_status = function()
      return { cmdline = false, floating = true }
    end
    renderer.set_suppressed = function() end
    ui.has_popup_or_floating_windows = function()
      return true
    end
    vim.fn.getcmdtype = function()
      return ""
    end

    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buf)
    vim.bo[buf].filetype = "markdown"
    render_latex.setup({ install = { auto = false } })
    queued = {}

    vim.api.nvim_exec_autocmds("BufEnter", { buffer = buf, modeline = false })

    renderer.queue = previous_queue
    renderer.attach = previous_attach
    renderer.suppression_status = previous_suppression
    renderer.set_suppressed = previous_set_suppressed
    ui.has_popup_or_floating_windows = previous_has_popup
    vim.fn.getcmdtype = previous_getcmdtype

    assert.are.same({ buf }, queued)
  end)
end)

describe("render_latex.ui", function()
  it("keeps completion popups suppressed", function()
    local previous_pumvisible = vim.fn.pumvisible
    vim.fn.pumvisible = function()
      return 1
    end

    local ok, detected = pcall(ui.has_popup_or_floating_windows)
    vim.fn.pumvisible = previous_pumvisible

    assert.is_true(ok)
    assert.is_true(detected)
  end)

  it("reports floating window details for diagnostics", function()
    local buf = vim.api.nvim_create_buf(false, true)
    local win = vim.api.nvim_open_win(buf, false, {
      relative = "editor",
      row = 1,
      col = 1,
      width = 10,
      height = 1,
      style = "minimal",
    })

    local ok, floats = pcall(ui.floating_windows)
    vim.api.nvim_win_close(win, true)

    assert.is_true(ok)
    assert.are.equal(1, #floats)
    assert.are.equal(win, floats[1].winid)
    assert.are.equal("editor", floats[1].relative)
    assert.are.equal(10, floats[1].width)
    assert.are.equal(1, floats[1].height)
  end)

  it("does not suppress image placement for floating windows", function()
    local buf = vim.api.nvim_create_buf(false, true)
    local win = vim.api.nvim_open_win(buf, false, {
      relative = "editor",
      row = 1,
      col = 1,
      width = 10,
      height = 1,
      style = "minimal",
      focusable = false,
    })

    local ok, detected = pcall(ui.has_popup_or_floating_windows)
    vim.api.nvim_win_close(win, true)

    assert.is_true(ok)
    assert.is_false(detected)
  end)

  it("does not suppress command-line UI when command-line hiding is disabled", function()
    config.setup({ render = { hide_on_cmdline = false } })
    local previous_getcmdtype = vim.fn.getcmdtype
    vim.fn.getcmdtype = function()
      return ":"
    end
    local buf = vim.api.nvim_create_buf(false, true)
    local win = vim.api.nvim_open_win(buf, false, {
      relative = "editor",
      row = 1,
      col = 1,
      width = 10,
      height = 1,
      style = "minimal",
    })

    local ok, detected = pcall(ui.has_popup_or_floating_windows)
    vim.api.nvim_win_close(win, true)
    vim.fn.getcmdtype = previous_getcmdtype
    config.setup()

    assert.is_true(ok)
    assert.is_false(detected)
  end)

  it("suppresses command-line UI when command-line hiding is enabled", function()
    config.setup({ render = { hide_on_cmdline = true } })
    local previous_getcmdtype = vim.fn.getcmdtype
    vim.fn.getcmdtype = function()
      return ":"
    end

    local ok, detected = pcall(ui.has_popup_or_floating_windows)
    vim.fn.getcmdtype = previous_getcmdtype
    config.setup()

    assert.is_true(ok)
    assert.is_true(detected)
  end)
end)

describe("render_latex.compat", function()
  it("reports required API support", function()
    local status = compat.summary()
    assert.is_table(status)
    assert.is_boolean(status.supported)
    assert.is_table(status.missing)
  end)
end)

describe("render_latex.doctor", function()
  it("builds a diagnostics buffer payload", function()
    local lines = render_latex.doctor_lines()
    local text = table.concat(lines, "\n")

    assert.matches("# render%-latex doctor", text)
    assert.matches("image backend status", text)
    assert.matches("hide on cmdline", text)
    assert.matches("active floating windows", text)
    assert.matches("kitty probing", text)
    assert.matches("tmux passthrough", text)
    assert.matches("## render%-markdown.nvim", text)
    assert.matches("status:", text)
    assert.matches("## obsidian.nvim", text)
    assert.matches("The render loop does not inspect other plugins", text)
  end)

  it("includes active floating window details", function()
    local buf = vim.api.nvim_create_buf(false, true)
    local win = vim.api.nvim_open_win(buf, false, {
      relative = "editor",
      row = 2,
      col = 3,
      width = 12,
      height = 4,
      style = "minimal",
      focusable = false,
      zindex = 80,
    })

    local lines = render_latex.doctor_lines()
    vim.api.nvim_win_close(win, true)
    local text = table.concat(lines, "\n")

    assert.matches("active floating windows: 1", text)
    assert.matches("winid: " .. tostring(win), text)
    assert.matches("relative: editor", text)
    assert.matches("focusable: false", text)
    assert.matches("zindex: 80", text)
    assert.matches("width: 12", text)
    assert.matches("height: 4", text)
  end)

  it("includes backend availability in tmux diagnostics", function()
    local previous_open_scratch = util.open_scratch
    local opened
    util.open_scratch = function(lines, filetype)
      opened = { lines = lines, filetype = filetype }
    end

    local ok, err = pcall(render_latex.tmux_check)

    util.open_scratch = previous_open_scratch

    assert.is_true(ok, err)
    local text = table.concat(opened.lines, "\n")
    assert.are.equal("markdown", opened.filetype)
    assert.matches("backend available", text)
    assert.matches("image backend status", text)
    assert.matches("kitty available", text)
    assert.matches("kitty probing", text)
    assert.matches("tmux passthrough", text)
  end)
end)

describe("render_latex.integrations", function()
  it("reports render-markdown as unloaded by default", function()
    local previous = package.loaded["render-markdown"]
    local previous_state = package.loaded["render-markdown.state"]
    package.loaded["render-markdown"] = nil
    package.loaded["render-markdown.state"] = nil

    local status = integrations.status(0).render_markdown

    package.loaded["render-markdown"] = previous
    package.loaded["render-markdown.state"] = previous_state

    assert.is_false(status.loaded)
    assert.are.equal("not loaded", status.status)
    assert.is_nil(status.action)
  end)

  it("detects render-markdown LaTeX conflict when loaded", function()
    local previous = package.loaded["render-markdown"]
    local previous_state = package.loaded["render-markdown.state"]
    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].filetype = "markdown"
    package.loaded["render-markdown"] = {}
    package.loaded["render-markdown.state"] = {
      enabled = true,
      get = function()
        return { enabled = true, latex = { enabled = true } }
      end,
    }

    local conflict, status = integrations.render_markdown_conflict(buf)

    package.loaded["render-markdown"] = previous
    package.loaded["render-markdown.state"] = previous_state

    assert.is_true(conflict)
    assert.is_true(status.loaded)
    assert.is_true(status.global_enabled)
    assert.is_true(status.buffer_enabled)
    assert.is_true(status.render_latex_active)
    assert.is_true(status.latex_enabled)
    assert.is_true(status.conflict)
    assert.are.equal("conflict detected", status.status)
    assert.are.equal("set render-markdown latex.enabled=false", status.action)
  end)

  it("accepts render-markdown with LaTeX disabled", function()
    local previous = package.loaded["render-markdown"]
    local previous_state = package.loaded["render-markdown.state"]
    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].filetype = "markdown"
    package.loaded["render-markdown"] = {}
    package.loaded["render-markdown.state"] = {
      enabled = true,
      get = function()
        return { enabled = true, latex = { enabled = false } }
      end,
    }

    local conflict, status = integrations.render_markdown_conflict(buf)

    package.loaded["render-markdown"] = previous
    package.loaded["render-markdown.state"] = previous_state

    assert.is_false(conflict)
    assert.is_false(status.latex_enabled)
    assert.is_false(status.conflict)
    assert.are.equal("compatible; render-markdown LaTeX rendering is disabled", status.status)
    assert.is_nil(status.action)
  end)

  it("detects render-markdown when only state is loaded", function()
    local previous = package.loaded["render-markdown"]
    local previous_state = package.loaded["render-markdown.state"]
    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].filetype = "markdown"
    package.loaded["render-markdown"] = nil
    package.loaded["render-markdown.state"] = {
      enabled = true,
      get = function()
        return { enabled = true, latex = { enabled = false } }
      end,
    }

    local status = integrations.status(buf).render_markdown

    package.loaded["render-markdown"] = previous
    package.loaded["render-markdown.state"] = previous_state

    assert.is_true(status.loaded)
    assert.is_true(status.inspectable)
    assert.is_false(status.conflict)
  end)

  it(
    "reports unknown render-markdown LaTeX settings without a hard conflict off markdown",
    function()
      local previous = package.loaded["render-markdown"]
      local previous_state = package.loaded["render-markdown.state"]
      local markdown = vim.api.nvim_create_buf(false, true)
      local python = vim.api.nvim_create_buf(false, true)
      vim.bo[markdown].filetype = "markdown"
      vim.bo[python].filetype = "python"
      package.loaded["render-markdown"] = {}
      package.loaded["render-markdown.state"] = {
        enabled = true,
        get = function()
          return { enabled = true }
        end,
      }

      local markdown_conflict, markdown_status = integrations.render_markdown_conflict(markdown)
      local python_conflict, python_status = integrations.render_markdown_conflict(python)

      package.loaded["render-markdown"] = previous
      package.loaded["render-markdown.state"] = previous_state

      assert.is_true(markdown_conflict)
      assert.are.equal("loaded; LaTeX setting unknown", markdown_status.status)
      assert.is_false(python_conflict)
      assert.is_false(python_status.render_latex_active)
      assert.are.equal("render-latex inactive for this buffer", python_status.status)
    end
  )

  it("does not report render-markdown conflict when disabled for the buffer", function()
    local previous = package.loaded["render-markdown"]
    local previous_state = package.loaded["render-markdown.state"]
    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].filetype = "markdown"
    package.loaded["render-markdown"] = {}
    package.loaded["render-markdown.state"] = {
      enabled = true,
      get = function()
        return { enabled = false, latex = { enabled = true } }
      end,
    }

    local conflict, status = integrations.render_markdown_conflict(buf)

    package.loaded["render-markdown"] = previous
    package.loaded["render-markdown.state"] = previous_state

    assert.is_false(conflict)
    assert.is_false(status.buffer_enabled)
    assert.are.equal("render-markdown disabled for this buffer", status.status)
  end)

  it("reports obsidian as loaded without requiring config changes", function()
    local previous = package.loaded.obsidian
    package.loaded.obsidian = {
      workspace = { name = "test-vault" },
    }

    local status = integrations.status(0).obsidian

    package.loaded.obsidian = previous

    assert.is_true(status.loaded)
    assert.is_true(status.client_available)
    assert.are.equal("test-vault", status.workspace)
    assert.are.equal("compatible; no special render-latex config is required", status.status)
    assert.is_nil(status.action)
  end)
end)

describe("render_latex.image_backend", function()
  local previous_kitty
  local previous_wezterm
  local previous_ghostty
  local previous_term
  local previous_term_program
  local previous_tmux
  local previous_send
  local previous_chan_send
  local previous_img
  local previous_executable
  local previous_tmux_option

  before_each(function()
    previous_kitty = vim.env.KITTY_WINDOW_ID
    previous_wezterm = vim.env.WEZTERM_EXECUTABLE
    previous_ghostty = vim.env.GHOSTTY_RESOURCES_DIR
    previous_term = vim.env.TERM
    previous_term_program = vim.env.TERM_PROGRAM
    previous_tmux = vim.env.TMUX
    previous_send = vim.api.nvim_ui_send
    previous_chan_send = vim.api.nvim_chan_send
    previous_img = vim.ui.img
    previous_executable = vim.fn.executable
    previous_tmux_option = tmux.option
    image_backend.reset_for_tests()
    config.setup()
  end)

  after_each(function()
    vim.env.KITTY_WINDOW_ID = previous_kitty
    vim.env.WEZTERM_EXECUTABLE = previous_wezterm
    vim.env.GHOSTTY_RESOURCES_DIR = previous_ghostty
    vim.env.TERM = previous_term
    vim.env.TERM_PROGRAM = previous_term_program
    vim.env.TMUX = previous_tmux
    vim.api.nvim_ui_send = previous_send
    vim.api.nvim_chan_send = previous_chan_send
    vim.ui.img = previous_img
    vim.fn.executable = previous_executable
    tmux.option = previous_tmux_option
    image_backend.reset_for_tests()
    config.setup()
  end)

  it("uses explicit nvim backend when available", function()
    vim.ui.img = {
      set = function() end,
      get = function() end,
      del = function() end,
    }
    config.setup({ image = { backend = "nvim" } })

    local backend, name, reason = image_backend.get()

    assert.is_truthy(backend)
    assert.are.equal("nvim", name)
    assert.is_nil(reason)
  end)

  it("reports unavailable explicit nvim backend without vim.ui.img", function()
    vim.ui.img = {}
    config.setup({ image = { backend = "nvim" } })

    local backend, name, reason = image_backend.get()

    assert.is_nil(backend)
    assert.are.equal("nvim", name)
    assert.are.equal("vim.ui.img is unavailable", reason)
  end)

  it("prefers kitty in tmux auto mode when passthrough is available", function()
    vim.ui.img = {
      set = function() end,
      get = function() end,
      del = function() end,
    }
    config.setup({ image = { backend = "auto" } })
    vim.env.TMUX = "/tmp/tmux-1000/default,1,0"
    vim.env.KITTY_WINDOW_ID = "1"
    vim.api.nvim_ui_send = function() end
    vim.fn.executable = function(name)
      return name == "tmux" and 1 or previous_executable(name)
    end
    tmux.option = function()
      return "on"
    end

    local backend, name, reason = image_backend.get()

    assert.is_truthy(backend)
    assert.are.equal("kitty", name)
    assert.is_nil(reason)
  end)

  it("falls back to nvim in tmux auto mode when kitty is unavailable", function()
    vim.ui.img = {
      set = function() end,
      get = function() end,
      del = function() end,
    }
    config.setup({ image = { backend = "auto" } })
    vim.env.TMUX = "/tmp/tmux-1000/default,1,0"
    vim.env.KITTY_WINDOW_ID = nil
    vim.env.WEZTERM_EXECUTABLE = nil
    vim.env.GHOSTTY_RESOURCES_DIR = nil
    vim.env.TERM = "screen-256color"
    vim.env.TERM_PROGRAM = nil
    vim.fn.executable = function(name)
      return name == "tmux" and 1 or previous_executable(name)
    end
    tmux.option = function()
      return "off"
    end

    local backend, name, reason = image_backend.get()

    assert.is_truthy(backend)
    assert.are.equal("nvim", name)
    assert.is_nil(reason)
  end)

  it("requires tmux passthrough and a known outer terminal for kitty", function()
    vim.ui.img = {}
    config.setup({ image = { backend = "kitty" } })
    vim.env.TMUX = "/tmp/tmux-1000/default,1,0"
    vim.api.nvim_ui_send = function() end
    vim.env.KITTY_WINDOW_ID = nil
    vim.env.WEZTERM_EXECUTABLE = nil
    vim.env.GHOSTTY_RESOURCES_DIR = nil
    vim.env.TERM = "screen-256color"
    vim.env.TERM_PROGRAM = nil
    vim.fn.executable = function(name)
      return name == "tmux" and 1 or previous_executable(name)
    end
    tmux.option = function()
      return "off"
    end

    local backend, _, reason = image_backend.get()
    assert.is_nil(backend)
    assert.are.equal("tmux allow-passthrough is not enabled", reason)

    image_backend.reset_for_tests()
    tmux.option = function()
      return "on"
    end

    config.setup({ image = { backend = "auto" } })
    vim.env.KITTY_WINDOW_ID = ""
    backend, _, reason = image_backend.get()
    assert.is_nil(backend)
    assert.are.equal(
      "tmux outer terminal is not known to support Kitty graphics; set image.backend = 'kitty' to force it",
      reason
    )

    config.setup({ image = { backend = "kitty" } })
    image_backend.reset_for_tests()
    vim.api.nvim_ui_send = function() end
    backend, _, reason = image_backend.get()
    assert.is_truthy(backend)
    assert.is_nil(reason)

    vim.env.KITTY_WINDOW_ID = "1"
    image_backend.reset_for_tests()
    backend, _, reason = image_backend.get()

    assert.is_truthy(backend)
    assert.is_nil(reason)
  end)

  it("reports unavailable explicit kitty backend without terminal support", function()
    config.setup({ image = { backend = "kitty" } })
    vim.api.nvim_ui_send = function() end
    vim.env.KITTY_WINDOW_ID = nil
    vim.env.WEZTERM_EXECUTABLE = nil
    vim.env.GHOSTTY_RESOURCES_DIR = nil
    vim.env.TERM = "xterm-256color"
    vim.env.TERM_PROGRAM = nil
    vim.env.TMUX = nil

    local backend, _, reason = image_backend.get()

    assert.is_nil(backend)
    assert.is_truthy(reason)
  end)

  it("falls back to nvim in tmux auto mode when kitty cannot be emitted", function()
    vim.ui.img = {
      set = function() end,
      get = function() end,
      del = function() end,
    }
    config.setup({ image = { backend = "auto" } })
    vim.env.TMUX = "/tmp/tmux-1000/default,1,0"
    vim.env.KITTY_WINDOW_ID = "1"
    vim.api.nvim_ui_send = nil
    vim.api.nvim_chan_send = nil
    vim.fn.executable = function(name)
      return name == "tmux" and 1 or previous_executable(name)
    end
    tmux.option = function()
      return "on"
    end

    local backend, name, reason = image_backend.get()
    local status = image_backend.status()

    assert.is_truthy(backend)
    assert.are.equal("nvim", name)
    assert.is_nil(reason)
    assert.is_false(status.kitty_available)
  end)

  it("uses stderr raw output for kitty on older Neovim", function()
    local sent = {}
    vim.ui.img = nil
    config.setup({ image = { backend = "auto" } })
    vim.env.TMUX = "/tmp/tmux-1000/default,1,0"
    vim.env.KITTY_WINDOW_ID = "1"
    vim.api.nvim_ui_send = nil
    vim.api.nvim_chan_send = function(channel, data)
      sent[#sent + 1] = { channel = channel, data = data }
    end
    vim.fn.executable = function(name)
      return name == "tmux" and 1 or previous_executable(name)
    end
    tmux.option = function()
      return "on"
    end

    local backend, name, reason = image_backend.get()

    assert.is_truthy(backend)
    assert.are.equal("kitty", name)
    assert.is_nil(reason)

    local id = backend.set("png", { row = 1, col = 1, width = 2, height = 2 })
    backend.del(id)

    assert.is_true(#sent > 0)
    assert.are.equal(tonumber(vim.v.stderr), sent[1].channel)
  end)

  it("does not probe kitty support when raw terminal output is unavailable", function()
    config.setup({ image = { backend = "kitty" } })
    vim.env.KITTY_WINDOW_ID = nil
    vim.env.WEZTERM_EXECUTABLE = nil
    vim.env.GHOSTTY_RESOURCES_DIR = nil
    vim.env.TERM = "xterm-256color"
    vim.env.TERM_PROGRAM = nil
    vim.env.TMUX = nil
    vim.api.nvim_ui_send = nil
    vim.api.nvim_chan_send = nil

    local backend, _, reason = image_backend.get()
    local status = image_backend.status()

    assert.is_nil(backend)
    assert.are.equal("raw terminal output is unavailable for Kitty graphics", reason)
    assert.is_false(status.kitty_probing)
    assert.is_false(status.kitty_available)
  end)

  it("treats Ghostty as a known kitty-compatible terminal", function()
    config.setup({ image = { backend = "kitty" } })
    vim.env.KITTY_WINDOW_ID = nil
    vim.env.WEZTERM_EXECUTABLE = nil
    vim.env.GHOSTTY_RESOURCES_DIR = nil
    vim.env.TERM = "xterm-ghostty"
    vim.env.TERM_PROGRAM = nil
    vim.env.TMUX = nil
    vim.api.nvim_ui_send = function() end

    local backend, name, reason = image_backend.get()
    local status = image_backend.status()

    assert.is_truthy(backend)
    assert.are.equal("kitty", name)
    assert.is_nil(reason)
    assert.is_true(status.kitty_available)
    assert.is_false(status.kitty_probing)
  end)

  it("detects Ghostty from TERM_PROGRAM", function()
    config.setup({ image = { backend = "kitty" } })
    vim.env.KITTY_WINDOW_ID = nil
    vim.env.WEZTERM_EXECUTABLE = nil
    vim.env.GHOSTTY_RESOURCES_DIR = nil
    vim.env.TERM = "xterm-256color"
    vim.env.TERM_PROGRAM = "ghostty"
    vim.env.TMUX = nil
    vim.api.nvim_ui_send = function() end

    local backend = image_backend.get()

    assert.is_truthy(backend)
  end)

  it("probes kitty support for unknown compatible terminals", function()
    local sent = {}
    config.setup({ image = { backend = "kitty" } })
    vim.env.KITTY_WINDOW_ID = nil
    vim.env.WEZTERM_EXECUTABLE = nil
    vim.env.GHOSTTY_RESOURCES_DIR = nil
    vim.env.TERM = "xterm-direct"
    vim.env.TERM_PROGRAM = "unknown"
    vim.env.TMUX = nil
    vim.api.nvim_ui_send = function(sequence)
      sent[#sent + 1] = sequence
    end

    local backend, _, reason = image_backend.get()
    local status = image_backend.status()

    assert.is_nil(backend)
    assert.is_truthy(reason)
    assert.is_true(status.kitty_probing)
    assert.are.equal(1, #sent)
    assert.is_truthy(sent[1]:match("\027_Gi=%d+,s=1,v=1,a=q,t=d,f=24;AAAA\027\\\027%[c"))
  end)

  it("caches kitty support after a successful protocol response", function()
    local sent = {}
    config.setup({ image = { backend = "kitty" } })
    vim.env.KITTY_WINDOW_ID = nil
    vim.env.WEZTERM_EXECUTABLE = nil
    vim.env.GHOSTTY_RESOURCES_DIR = nil
    vim.env.TERM = "xterm-direct"
    vim.env.TERM_PROGRAM = "unknown"
    vim.env.TMUX = nil
    vim.api.nvim_ui_send = function(sequence)
      sent[#sent + 1] = sequence
    end

    local backend = image_backend.get()
    local request_id = sent[1]:match("\027_Gi=(%d+),")
    vim.api.nvim_exec_autocmds("TermResponse", {
      data = { sequence = ("\027_Gi=%s;OK\027\\"):format(request_id) },
    })

    backend = image_backend.get()

    assert.is_truthy(backend)
    assert.is_false(image_backend.status().kitty_probing)
    assert.are.equal(1, #sent)
  end)

  it("keeps probing when DA1 arrives before the kitty response", function()
    local sent = {}
    config.setup({ image = { backend = "kitty" } })
    vim.env.KITTY_WINDOW_ID = nil
    vim.env.WEZTERM_EXECUTABLE = nil
    vim.env.GHOSTTY_RESOURCES_DIR = nil
    vim.env.TERM = "xterm-direct"
    vim.env.TERM_PROGRAM = "unknown"
    vim.env.TMUX = nil
    vim.api.nvim_ui_send = function(sequence)
      sent[#sent + 1] = sequence
    end

    image_backend.get()
    local request_id = sent[1]:match("\027_Gi=(%d+),")
    vim.api.nvim_exec_autocmds("TermResponse", {
      data = { sequence = "\027[?62;c" },
    })

    local backend, _, reason = image_backend.get()

    assert.is_nil(backend)
    assert.is_truthy(reason)
    assert.is_true(image_backend.status().kitty_probing)
    assert.are.equal(1, #sent)

    vim.api.nvim_exec_autocmds("TermResponse", {
      data = { sequence = ("\027_Gi=%s;OK\027\\"):format(request_id) },
    })

    backend = image_backend.get()
    assert.is_truthy(backend)
    assert.is_false(image_backend.status().kitty_probing)
  end)

  it("accepts the Neovim 0.10 TermResponse string shape", function()
    local sent = {}
    config.setup({ image = { backend = "kitty" } })
    vim.env.KITTY_WINDOW_ID = nil
    vim.env.WEZTERM_EXECUTABLE = nil
    vim.env.GHOSTTY_RESOURCES_DIR = nil
    vim.env.TERM = "xterm-direct"
    vim.env.TERM_PROGRAM = "unknown"
    vim.env.TMUX = nil
    vim.api.nvim_ui_send = function(sequence)
      sent[#sent + 1] = sequence
    end

    image_backend.get()
    local request_id = sent[1]:match("\027_Gi=(%d+),")
    vim.api.nvim_exec_autocmds("TermResponse", {
      data = ("\027_Gi=%s;OK\027\\"):format(request_id),
    })

    assert.is_truthy(image_backend.get())
    assert.is_false(image_backend.status().kitty_probing)
  end)
end)

describe("render_latex.image_backends.kitty", function()
  it("batches placement and deletion updates into one ui send", function()
    local previous_send = vim.api.nvim_ui_send
    local previous_tmux = vim.env.TMUX
    local previous_count = vim.env.TMUX_NEST_COUNT
    local sent = {}

    package.loaded["render_latex.image_backends.kitty"] = nil
    local kitty = require("render_latex.image_backends.kitty")

    vim.api.nvim_ui_send = function(data)
      sent[#sent + 1] = data
    end
    vim.env.TMUX = nil
    vim.env.TMUX_NEST_COUNT = nil

    local id = kitty.set("png", { row = 1, col = 1, width = 2, height = 2 })
    assert.are.equal(2, #sent)

    kitty.begin_batch()
    kitty.set(id, { row = 2, col = 3, width = 2, height = 2 })
    kitty.del(id)
    assert.are.equal(2, #sent)
    kitty.flush_batch()

    vim.api.nvim_ui_send = previous_send
    vim.env.TMUX = previous_tmux
    vim.env.TMUX_NEST_COUNT = previous_count

    assert.are.equal(3, #sent)
    assert.is_truthy(sent[3]:find("a=p", 1, true))
    assert.is_truthy(sent[3]:find("a=d", 1, true))
  end)

  it("falls back to stderr channel sends", function()
    local previous_send = vim.api.nvim_ui_send
    local previous_chan_send = vim.api.nvim_chan_send
    local previous_tmux = vim.env.TMUX
    local sent = {}

    package.loaded["render_latex.image_backends.kitty"] = nil
    local kitty = require("render_latex.image_backends.kitty")

    vim.api.nvim_ui_send = nil
    vim.api.nvim_chan_send = function(channel, data)
      sent[#sent + 1] = { channel = channel, data = data }
    end
    vim.env.TMUX = nil

    local id = kitty.set("png", { row = 1, col = 1, width = 2, height = 2 })
    kitty.del(id)

    vim.api.nvim_ui_send = previous_send
    vim.api.nvim_chan_send = previous_chan_send
    vim.env.TMUX = previous_tmux

    assert.is_true(#sent >= 2)
    assert.are.equal(tonumber(vim.v.stderr), sent[1].channel)
    assert.is_truthy(sent[1].data:find("a=t", 1, true))
    assert.is_truthy(sent[2].data:find("a=p", 1, true))
  end)

  it("sends each virtual image once and frees it with its last handle", function()
    local previous_send = vim.api.nvim_ui_send
    local previous_tmux = vim.env.TMUX
    local sent = {}

    package.loaded["render_latex.image_backends.kitty"] = nil
    local kitty = require("render_latex.image_backends.kitty")

    vim.api.nvim_ui_send = function(data)
      sent[#sent + 1] = data
    end
    vim.env.TMUX = nil

    local first = kitty.set_virtual("png", { key = "eq", width = 4, height = 2 })
    local second = kitty.set_virtual("png", { key = "eq", width = 4, height = 2 })
    local sent_after_set = #sent
    local first_image, second_image = kitty.image_id(first), kitty.image_id(second)
    kitty.del(first)
    local sent_after_first_del = #sent
    kitty.del(second)

    vim.api.nvim_ui_send = previous_send
    vim.env.TMUX = previous_tmux

    assert.are_not.equal(first, second)
    assert.is_not_nil(first_image)
    assert.are.equal(first_image, second_image)
    assert.are.equal(2, sent_after_set)
    assert.is_truthy(sent[1]:find("a=t", 1, true))
    assert.is_truthy(sent[2]:find("U=1", 1, true))
    assert.is_truthy(sent[2]:find("c=4", 1, true))
    assert.is_truthy(sent[2]:find("r=2", 1, true))
    assert.are.equal(2, sent_after_first_del)
    assert.are.equal(3, #sent)
    assert.is_truthy(sent[3]:find("d=I", 1, true))
  end)

  it("sends virtual images again under the same id", function()
    local previous_send = vim.api.nvim_ui_send
    local previous_tmux = vim.env.TMUX
    local sent = {}

    package.loaded["render_latex.image_backends.kitty"] = nil
    local kitty = require("render_latex.image_backends.kitty")

    vim.api.nvim_ui_send = function(data)
      sent[#sent + 1] = data
    end
    vim.env.TMUX = nil

    local handle = kitty.set_virtual("png", { key = "eq", width = 4, height = 2 })
    kitty.set_virtual("png", { key = "other", width = 1, height = 1 })
    local image_id = kitty.image_id(handle)
    sent = {}
    local count = kitty.resend_virtual({ eq = "png", missing = "png" })

    vim.api.nvim_ui_send = previous_send
    vim.env.TMUX = previous_tmux

    assert.are.equal(1, count)
    assert.are.equal(2, #sent)
    assert.is_truthy(sent[1]:find("a=t", 1, true))
    assert.is_truthy(sent[1]:find("i=" .. image_id, 1, true))
    assert.is_truthy(sent[2]:find("U=1", 1, true))
    assert.is_truthy(sent[2]:find("i=" .. image_id, 1, true))
    assert.is_truthy(sent[2]:find("c=4", 1, true))
    assert.is_truthy(sent[2]:find("r=2", 1, true))
    assert.are.equal(image_id, kitty.image_id(handle))
  end)

  it("frees only its own virtual images when deleting everything", function()
    local previous_send = vim.api.nvim_ui_send
    local previous_tmux = vim.env.TMUX
    local sent = {}

    package.loaded["render_latex.image_backends.kitty"] = nil
    local kitty = require("render_latex.image_backends.kitty")

    vim.api.nvim_ui_send = function(data)
      sent[#sent + 1] = data
    end
    vim.env.TMUX = nil

    local handle = kitty.set_virtual("png", { key = "eq", width = 1, height = 1 })
    local image_id = kitty.image_id(handle)
    sent = {}
    kitty.del(math.huge)

    vim.api.nvim_ui_send = previous_send
    vim.env.TMUX = previous_tmux

    assert.are.equal(1, #sent)
    assert.is_truthy(sent[1]:find("d=I", 1, true))
    assert.is_truthy(sent[1]:find("i=" .. image_id, 1, true))
    assert.is_nil(sent[1]:find("d=A", 1, true))
    assert.is_nil(kitty.image_id(handle))
  end)

  it("encodes the row and column of each placeholder cell", function()
    local kitty = require("render_latex.image_backends.kitty")
    local row = kitty.placeholder_row(2, 3)
    local placeholder = vim.fn.nr2char(0x10EEEE)
    local marks = { vim.fn.nr2char(0x0305), vim.fn.nr2char(0x030D), vim.fn.nr2char(0x030E) }

    assert.are.equal(
      placeholder
        .. marks[2]
        .. marks[1]
        .. placeholder
        .. marks[2]
        .. marks[2]
        .. placeholder
        .. marks[2]
        .. marks[3],
      row
    )
  end)

  it("uses placeholders only where they can work", function()
    local kitty = require("render_latex.image_backends.kitty")
    local previous_termguicolors = vim.o.termguicolors
    local previous_term_program = vim.env.TERM_PROGRAM
    local previous_wezterm = vim.env.WEZTERM_EXECUTABLE
    vim.env.WEZTERM_EXECUTABLE = nil
    vim.env.TERM_PROGRAM = "ghostty"

    local results = {}
    vim.o.termguicolors = true
    config.setup()
    results.auto = kitty.placeholders()
    config.setup({ image = { placeholders = false } })
    results.disabled = kitty.placeholders()
    config.setup()
    vim.env.TERM_PROGRAM = "WezTerm"
    results.wezterm = kitty.placeholders()
    config.setup({ image = { placeholders = true } })
    results.forced_wezterm = kitty.placeholders()
    vim.o.termguicolors = false
    results.no_truecolor = kitty.placeholders()

    vim.o.termguicolors = previous_termguicolors
    vim.env.TERM_PROGRAM = previous_term_program
    vim.env.WEZTERM_EXECUTABLE = previous_wezterm
    config.setup()

    assert.is_true(results.auto)
    assert.is_false(results.disabled)
    assert.is_false(results.wezterm)
    assert.is_true(results.forced_wezterm)
    assert.is_false(results.no_truecolor)
  end)
end)

describe("render_latex.install", function()
  it("resolves configured worker path", function()
    local previous_executable = vim.fn.executable
    vim.fn.executable = function(path)
      return path == "/tmp/render-latex-worker-test" and 1 or 0
    end

    config.setup({ worker = { bin = "/tmp/render-latex-worker-test" } })
    assert.are.equal("/tmp/render-latex-worker-test", install.ensure_worker_path())

    vim.fn.executable = previous_executable
    config.setup()
  end)

  it("reports configured worker paths that are not executable", function()
    local previous_executable = vim.fn.executable
    vim.fn.executable = function()
      return 0
    end

    config.setup({ worker = { bin = "/tmp/missing-render-latex-worker" } })
    local status = install.status()

    vim.fn.executable = previous_executable
    config.setup()

    assert.is_nil(status.path)
    assert.are.equal("config", status.source)
    assert.matches("not executable", status.path_error)
  end)
end)

describe("render_latex.worker", function()
  it("discards queued output from a replaced worker", function()
    local previous_spawn, previous_pipe = vim.uv.spawn, vim.uv.new_pipe
    local previous_executable = vim.fn.executable
    local pipes, writes = {}, {}
    local function fake_handle()
      local handle = { closed = false }
      function handle:is_closing()
        return self.closed
      end
      function handle:close()
        self.closed = true
      end
      function handle:read_start(callback)
        self.reader = callback
      end
      function handle:write(frame, callback)
        writes[#writes + 1] = vim.json.decode(frame:match("\r\n\r\n(.*)"))
        callback(nil)
        return true
      end
      return handle
    end
    vim.uv.new_pipe = function()
      local pipe = fake_handle()
      pipes[#pipes + 1] = pipe
      return pipe
    end
    vim.uv.spawn = function()
      return fake_handle(), 123
    end
    vim.fn.executable = function()
      return 1
    end
    config.setup({ worker = { bin = "/tmp/render-latex-worker-generation" } })
    local done, response, response_error
    local ok, err = pcall(function()
      worker.request("ping", {}, function() end)
      pipes[2].reader(nil, "Content-Length: 100000\r\n\r\n{")
      worker.stop()
      worker.request("ping", {}, function(result, failure)
        response, response_error, done = result, failure, true
      end)
      pipes[2].reader(nil, "stale output after restart")
      pipes[3].reader(nil, "old diagnostic")
      local body = vim.json.encode({ id = writes[#writes].id, result = { diagnostics = "pong" } })
      pipes[5].reader(nil, ("Content-Length: %d\r\n\r\n%s"):format(#body, body))
      assert.is_true(vim.wait(1000, function()
        return done
      end))
      assert.is_nil(response_error)
      assert.are.equal("pong", response.diagnostics)
      assert.are.equal(0, worker.status().pending)
    end)
    worker.stop()
    config.setup()
    vim.uv.spawn, vim.uv.new_pipe = previous_spawn, previous_pipe
    vim.fn.executable = previous_executable
    if not ok then
      error(err)
    end
  end)

  it("completes failed and timed out requests", function()
    local previous_spawn = vim.uv.spawn
    local previous_pipe = vim.uv.new_pipe
    local previous_executable = vim.fn.executable
    local callback_err

    local function fake_handle()
      local closed = false
      return {
        is_closing = function()
          return closed
        end,
        close = function()
          closed = true
        end,
        read_start = function() end,
        write = function(_, _, callback)
          if callback ~= nil then
            callback(nil)
          end
          return true
        end,
      }
    end

    vim.fn.executable = function(path)
      return path == "/tmp/render-latex-worker-timeout" and 1 or 0
    end
    vim.uv.new_pipe = function()
      return fake_handle()
    end
    vim.uv.spawn = function()
      return fake_handle(), 123
    end
    config.setup({ worker = { bin = "/tmp/render-latex-worker-timeout" } })
    worker.set_request_timeout_for_tests(1)

    worker.request("render_batch", { items = {} }, function(_, err)
      callback_err = err
    end)
    vim.wait(100, function()
      return callback_err ~= nil
    end)

    local pipe_count = 0
    local immediate_err
    vim.uv.new_pipe = function()
      pipe_count = pipe_count + 1
      local pipe = fake_handle()
      if pipe_count == 1 then
        pipe.write = function()
          return nil, "closed"
        end
      end
      return pipe
    end
    worker.request("render_batch", { items = {} }, function(_, err)
      immediate_err = err
    end)

    worker.set_request_timeout_for_tests(30000)
    worker.stop()
    config.setup()
    vim.uv.spawn = previous_spawn
    vim.uv.new_pipe = previous_pipe
    vim.fn.executable = previous_executable

    assert.are.equal("worker request timed out", callback_err)
    assert.are.equal("worker write failed: closed", immediate_err)
    assert.is_false(worker.status().running)
    assert.are.equal(0, worker.status().pending)
  end)
end)

describe("render_latex.renderer", function()
  it("does not run whole-buffer inline fallback for inactive-tab buffers", function()
    config.setup({ render_modes = { vim.api.nvim_get_mode().mode } })
    local previous_inline = detect.inline
    local previous_inline_ranges = detect.inline_ranges
    local inline_count = 0
    local inline_ranges_count = 0

    detect.inline = function()
      inline_count = inline_count + 1
      return {}
    end
    detect.inline_ranges = function(_, ranges)
      inline_ranges_count = inline_ranges_count + 1
      assert.are.same({}, ranges)
      return {}
    end

    local buf = vim.api.nvim_create_buf(true, true)
    vim.bo[buf].filetype = "markdown"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "inline $x$", "after" })

    renderer.render(buf)

    detect.inline = previous_inline
    detect.inline_ranges = previous_inline_ranges
    config.setup()

    assert.are.equal(0, inline_count)
    assert.are.equal(1, inline_ranges_count)
  end)

  local function with_jupynvim_render(opts, assertions)
    opts = opts or {}
    local previous_notebook = package.loaded["jupynvim.notebook"]
    local previous_backend_status = image_backend.status
    local previous_backend_get = image_backend.get
    local previous_request_batch = worker.request_batch
    local previous_viewport_range = viewport.viewport_range
    local previous_visible_text_bounds = viewport.visible_text_bounds
    local previous_readblob = vim.fn.readblob
    local previous_screenpos = vim.fn.screenpos
    local captured_opts
    local test_buf
    local live_images = {}
    local request_count = 0
    local set_count = 0
    local sep = "# %%[jupynvim:cell-sep]"

    package.loaded["jupynvim.notebook"] = {
      CELL_SEP = sep,
      get = function()
        return { cells = { { cell_type = "markdown" } } }
      end,
    }
    image_backend.status = function()
      return { available = true, name = "nvim" }
    end
    image_backend.get = function()
      return {
        set = function(data_or_id, set_opts)
          set_count = set_count + 1
          captured_opts = set_opts
          if opts.set_error then
            error("image placement failed")
          end
          local image_id = type(data_or_id) == "number" and data_or_id or set_count
          live_images[image_id] = true
          return image_id
        end,
        del = function(image_id)
          if image_id == math.huge then
            for id in pairs(live_images) do
              live_images[id] = nil
            end
          else
            live_images[image_id] = nil
          end
        end,
      },
        "nvim"
    end
    worker.request_batch = function(_, callback)
      request_count = request_count + 1
      callback({
        {
          error = nil,
          result = {
            width_px = opts.width_px or 500,
            height_px = opts.height_px or 20,
            png_path = "/tmp/render-latex-jupynvim-test.png",
            cache_key = "jupynvim-test-" .. request_count,
          },
        },
      }, nil)
    end
    viewport.viewport_range = function()
      return 0, 3
    end
    viewport.visible_text_bounds = function()
      if opts.bounds_unavailable then
        return nil, nil
      end
      return 1, 20
    end
    vim.fn.readblob = function()
      return "png"
    end
    vim.fn.screenpos = function()
      return { row = opts.position_unavailable and 0 or 1, col = 1, endcol = 1, curscol = 1 }
    end

    local ok, err = pcall(function()
      config.setup(opts.config)
      local buf = vim.api.nvim_create_buf(true, true)
      test_buf = buf
      vim.api.nvim_set_current_buf(buf)
      vim.bo[buf].filetype = "python"
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$", "x^2", "$$", "after" })
      vim.api.nvim_win_set_cursor(0, { 4, 0 })

      renderer.set_suppressed("cmdline", false)
      renderer.set_suppressed("floating", false)
      renderer.attach(buf)
      renderer.render(buf)
      local placed = vim.wait(1000, function()
        return opts.expect_no_image and request_count > 0 or set_count > 0 and captured_opts ~= nil
      end, 10)
      assert.is_true(placed)
      renderer.render(buf)
      if opts.expect_no_image then
        assert.are.equal(0, set_count)
      end

      assertions(buf, captured_opts, live_images)
    end)

    if test_buf ~= nil and vim.api.nvim_buf_is_valid(test_buf) then
      renderer.detach(test_buf)
      vim.api.nvim_buf_delete(test_buf, { force = true })
    end
    package.loaded["jupynvim.notebook"] = previous_notebook
    image_backend.status = previous_backend_status
    image_backend.get = previous_backend_get
    worker.request_batch = previous_request_batch
    viewport.viewport_range = previous_viewport_range
    viewport.visible_text_bounds = previous_visible_text_bounds
    vim.fn.readblob = previous_readblob
    vim.fn.screenpos = previous_screenpos
    config.setup()

    if not ok then
      error(err)
    end
  end

  it("draws display equations with placeholder text", function()
    local previous_backend_status = image_backend.status
    local previous_backend_get = image_backend.get
    local previous_request_batch = worker.request_batch
    local previous_viewport_range = viewport.viewport_range
    local previous_readblob = vim.fn.readblob
    local set_virtual_count = 0
    local released = {}
    local resent
    local test_buf
    local split_win
    local winminwidth = vim.o.winminwidth

    local backend = {
      placeholders = function()
        return true
      end,
      set_virtual = function(_, set_opts)
        set_virtual_count = set_virtual_count + 1
        return -set_virtual_count, set_opts
      end,
      image_id = function()
        return 0x123456
      end,
      placeholder_row = function(row, width)
        return ("row%d/%d"):format(row, width)
      end,
      set = function()
        error("fixed placements should not be used")
      end,
      del = function(handle)
        released[#released + 1] = handle
      end,
      resend_virtual = function(blobs)
        resent = blobs
        return vim.tbl_count(blobs)
      end,
    }
    image_backend.status = function()
      return { available = true, name = "kitty" }
    end
    image_backend.get = function()
      return backend, "kitty"
    end
    worker.request_batch = function(_, callback)
      callback({
        {
          result = {
            width_px = 40,
            height_px = 100,
            png_path = "/tmp/render-latex-placeholder-test.png",
            cache_key = "placeholder-test",
          },
        },
      }, nil)
    end
    viewport.viewport_range = function()
      return 0, 3
    end
    vim.fn.readblob = function()
      return "png"
    end

    local ok, err = pcall(function()
      config.setup({
        render_modes = { vim.api.nvim_get_mode().mode },
        render = { equation_labels = false, scale = 1 },
        image = { cell_width_px = 10, cell_height_px = 20 },
      })
      test_buf = vim.api.nvim_create_buf(true, true)
      vim.api.nvim_set_current_buf(test_buf)
      vim.bo[test_buf].filetype = "markdown"
      vim.api.nvim_buf_set_lines(test_buf, 0, -1, false, { "$$", "x^2", "$$", "after" })
      vim.api.nvim_win_set_cursor(0, { 4, 0 })
      renderer.set_suppressed("cmdline", false)
      renderer.set_suppressed("floating", false)
      renderer.attach(test_buf)
      renderer.render(test_buf)
      assert.is_true(vim.wait(1000, function()
        return set_virtual_count > 0
      end, 10))
      renderer.render(test_buf)

      local overlays = {}
      local reserved = {}
      for _, mark in
        ipairs(
          vim.api.nvim_buf_get_extmarks(
            test_buf,
            vim.api.nvim_get_namespaces()["render-latex-window-" .. vim.api.nvim_get_current_win()]
              or config.ns,
            0,
            -1,
            { details = true }
          )
        )
      do
        local details = mark[4]
        if details.virt_text_win_col ~= nil then
          overlays[mark[2]] = details.virt_text[1]
        end
        for _, line in ipairs(details.virt_lines or {}) do
          reserved[#reserved + 1] = line[2]
        end
      end

      -- 100px is 5 cell rows: row 1 on the first source line, 2 reserved rows
      -- below it, then rows 4 and 5 on the remaining source lines.
      local cells = math.ceil(40 / 10)
      assert.are.equal(1, set_virtual_count)
      assert.are.same({ ("row1/%d"):format(cells), "RenderLatexImage" .. 0x123456 }, overlays[0])
      assert.are.equal(("row4/%d"):format(cells), overlays[1] and overlays[1][1])
      assert.are.equal(("row5/%d"):format(cells), overlays[2] and overlays[2][1])
      assert.are.same(
        { ("row2/%d"):format(cells), ("row3/%d"):format(cells) },
        vim.tbl_map(function(chunk)
          return chunk[1]
        end, reserved)
      )
      local hl = vim.api.nvim_get_hl(0, { name = "RenderLatexImage" .. 0x123456 })
      assert.are.equal(0x123456, hl.fg)

      assert.are.equal(1, renderer.resend_images())
      assert.are.same({ ("placeholder-test:%d:5"):format(cells) }, vim.tbl_keys(resent))
      assert.are.equal("png", resent[("placeholder-test:%d:5"):format(cells)])

      if vim.api.nvim__ns_set then
        vim.o.winminwidth = 1
        local wide_win = vim.api.nvim_get_current_win()
        vim.cmd("vsplit")
        split_win = vim.api.nvim_get_current_win()
        vim.api.nvim_win_set_width(split_win, 16)
        vim.api.nvim_win_set_cursor(split_win, { 4, 0 })
        renderer.render(test_buf)
        local namespaces = vim.api.nvim_get_namespaces()
        local wide_ns = namespaces["render-latex-window-" .. wide_win]
        local split_ns = namespaces["render-latex-window-" .. split_win]
        local function marks(ns)
          return vim.api.nvim_buf_get_extmarks(test_buf, ns, 0, -1, { details = true })
        end
        local function offset(ns)
          for _, mark in ipairs(marks(ns)) do
            if mark[4].virt_text_win_col then
              return mark[4].virt_text_win_col
            end
          end
        end
        assert.is_not_nil(offset(wide_ns))
        assert.is_not_nil(offset(split_ns))
        assert.are_not.equal(offset(wide_ns), offset(split_ns))

        vim.api.nvim_win_set_width(split_win, 3)
        renderer.render(test_buf)
        assert.are.same({}, marks(split_ns)) -- no conceal or placeholder; source remains visible
        assert.is_not_nil(offset(wide_ns))

        vim.api.nvim_win_close(split_win, true)
        split_win = nil
        renderer.render(test_buf)
        assert.are.same({}, marks(split_ns))
      end
    end)

    if split_win and vim.api.nvim_win_is_valid(split_win) then
      vim.api.nvim_win_close(split_win, true)
    end
    vim.o.winminwidth = winminwidth
    if test_buf ~= nil and vim.api.nvim_buf_is_valid(test_buf) then
      renderer.detach(test_buf)
      vim.api.nvim_buf_delete(test_buf, { force = true })
    end
    image_backend.status = previous_backend_status
    image_backend.get = previous_backend_get
    worker.request_batch = previous_request_batch
    viewport.viewport_range = previous_viewport_range
    vim.fn.readblob = previous_readblob
    config.setup()

    if not ok then
      error(err)
    end
  end)

  it("resolves automatic render options", function()
    local opts = renderer.resolved_options()
    assert.is_truthy(opts.foreground)
    assert.is_truthy(opts.foreground_source)
    assert.is_true(opts.font_size > 0)
  end)

  it("reveals raw equations when image placement fails", function()
    with_jupynvim_render({ set_error = true }, function(buf)
      local marks = vim.api.nvim_buf_get_extmarks(buf, config.ns, 0, -1, { details = true })
      for _, mark in ipairs(marks) do
        assert.is_nil(mark[4].conceal)
      end
    end)
  end)

  it("reveals source when image geometry prevents placement and recovers after resizing", function()
    for _, options in ipairs({
      { height_px = 800 },
      { position_unavailable = true },
      { bounds_unavailable = true },
    }) do
      options.expect_no_image = true
      with_jupynvim_render(options, function(buf)
        local marks = vim.api.nvim_buf_get_extmarks(buf, config.ns, 0, -1, { details = true })
        for _, mark in ipairs(marks) do
          assert.is_nil(mark[4].conceal)
          assert.is_nil(mark[4].virt_lines)
        end
        vim.fn.screenpos = function()
          return { row = 1, col = 1 }
        end
        viewport.visible_text_bounds = function()
          return 1, 100
        end
        renderer.refresh_visible(buf)
        local concealed = false
        for _, mark in
          ipairs(vim.api.nvim_buf_get_extmarks(buf, config.ns, 0, -1, { details = true }))
        do
          concealed = concealed or mark[4].conceal ~= nil
        end
        assert.is_true(concealed)
      end)
    end
  end)

  it("keeps successful split placements and reveals source if every split fails", function()
    with_jupynvim_render({}, function(buf, _, live_images)
      local split
      local ok, err = pcall(function()
        vim.cmd("vsplit")
        split = vim.api.nvim_get_current_win()
        viewport.visible_text_bounds = function(winid)
          return 1, winid == split and 0 or 20
        end
        renderer.render(buf)
        assert.are.equal(1, vim.tbl_count(live_images))
        local function has_conceal()
          for _, mark in
            ipairs(vim.api.nvim_buf_get_extmarks(buf, config.ns, 0, -1, { details = true }))
          do
            if mark[4].conceal ~= nil then
              return true
            end
          end
          return false
        end
        assert.is_true(has_conceal())
        viewport.visible_text_bounds = function()
          return nil, nil
        end
        renderer.refresh_visible(buf)
        assert.are.equal(0, vim.tbl_count(live_images))
        assert.is_false(has_conceal())
        viewport.visible_text_bounds = function()
          return 1, 20
        end
        renderer.render(buf)
        assert.are.equal(2, vim.tbl_count(live_images))
        assert.is_true(has_conceal())
      end)
      if split ~= nil and vim.api.nvim_win_is_valid(split) then
        vim.api.nvim_win_close(split, true)
      end
      if not ok then
        error(err)
      end
    end)
  end)

  it("uses quote foreground for quoted display equations", function()
    config.setup({ render = { foreground = nil, match_text_color = true } })
    local previous_quote = vim.api.nvim_get_hl(0, { name = "@markup.quote", link = false })
    local previous_math = vim.api.nvim_get_hl(0, { name = "@markup.math", link = false })
    vim.api.nvim_set_hl(0, "@markup.quote", { fg = "#123456" })
    vim.api.nvim_set_hl(0, "@markup.math", { fg = "#abcdef" })

    local ok, err = pcall(function()
      local quoted = renderer.resolved_options({ quoted = true })
      local regular = renderer.resolved_options({ quoted = false })

      assert.are.equal("#123456", quoted.foreground)
      assert.are.equal("@markup.quote", quoted.foreground_source)
      assert.are.equal("#abcdef", regular.foreground)
      assert.are.equal("@markup.math", regular.foreground_source)
    end)

    vim.api.nvim_set_hl(0, "@markup.quote", previous_quote)
    vim.api.nvim_set_hl(0, "@markup.math", previous_math)
    if not ok then
      error(err)
    end
  end)

  it("rerenders visible equations when highlight colors change", function()
    config.setup({ render = { foreground = nil, match_text_color = true } })
    local previous_img = vim.ui.img
    local previous_backend_status = image_backend.status
    local previous_backend_get = image_backend.get
    local previous_request_batch = worker.request_batch
    local previous_detect_scan = detect.scan
    local previous_viewport_range = viewport.viewport_range
    local previous_visible_text_bounds = viewport.visible_text_bounds
    local previous_readblob = vim.fn.readblob
    local previous_math = vim.api.nvim_get_hl(0, { name = "@markup.math", link = false })
    local request_count = 0

    local backend = {
      set = function()
        return 1
      end,
      del = function() end,
      get = function()
        return nil
      end,
    }

    vim.ui.img = {
      set = function()
        return 1
      end,
      get = function()
        return nil
      end,
      del = function() end,
    }
    image_backend.status = function()
      return { available = true, name = "nvim" }
    end
    image_backend.get = function()
      return backend, "nvim"
    end
    worker.request_batch = function(_, callback)
      request_count = request_count + 1
      callback({
        {
          error = nil,
          result = {
            width_px = 10,
            height_px = 10,
            png_path = "/tmp/render-latex-theme-test.png",
            cache_key = "theme-test-" .. request_count,
          },
        },
      }, nil)
    end
    vim.fn.readblob = function()
      return "png"
    end
    detect.scan = function()
      return {
        {
          key = "display:1:3",
          start_row = 0,
          end_row = 2,
          text = "x^2",
          quoted = false,
        },
      }
    end
    viewport.viewport_range = function()
      return 0, 3
    end
    viewport.visible_text_bounds = function()
      return 1, 20
    end

    local buf = vim.api.nvim_create_buf(true, true)
    vim.api.nvim_set_current_buf(buf)
    vim.bo[buf].filetype = "markdown"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$", "x^2", "$$", "after" })
    vim.api.nvim_win_set_cursor(0, { 4, 0 })

    renderer.set_suppressed("cmdline", false)
    renderer.set_suppressed("floating", false)
    renderer.attach(buf)
    vim.api.nvim_set_hl(0, "@markup.math", { fg = "#111111" })
    renderer.render(buf)
    vim.wait(100, function()
      return request_count == 1
    end)

    vim.api.nvim_set_hl(0, "@markup.math", { fg = "#eeeeee" })
    renderer.render(buf)
    vim.wait(100, function()
      return request_count == 2
    end)

    vim.api.nvim_set_hl(0, "@markup.math", previous_math)
    worker.request_batch = previous_request_batch
    detect.scan = previous_detect_scan
    image_backend.status = previous_backend_status
    image_backend.get = previous_backend_get
    vim.fn.readblob = previous_readblob
    vim.ui.img = previous_img

    assert.are.equal(2, request_count)
  end)

  it("uses jupynvim cell margins and suppresses default labels", function()
    with_jupynvim_render({}, function(buf, captured_opts)
      assert.is_truthy(captured_opts)
      assert.is_true(captured_opts.col >= 3)

      local marks = vim.api.nvim_buf_get_extmarks(buf, config.ns, 0, -1, { details = true })
      local line_hl_marks = 0
      for _, mark in ipairs(marks) do
        local details = mark[4]
        if details.line_hl_group == "Normal" then
          line_hl_marks = line_hl_marks + 1
        end
        assert.not_equal({ { "Eq. 1", "Comment" } }, details.virt_text)
      end

      assert.are.equal(3, line_hl_marks)

      renderer.clear(buf)
      marks = vim.api.nvim_buf_get_extmarks(buf, config.ns, 0, -1, { details = true })
      for _, mark in ipairs(marks) do
        assert.not_equal("Normal", mark[4].line_hl_group)
      end
    end)
  end)

  it("reveals focused jupynvim equations in normal mode", function()
    local previous_notebook = package.loaded["jupynvim.notebook"]
    local previous_backend_status = image_backend.status
    local previous_backend_get = image_backend.get
    local previous_request_batch = worker.request_batch
    local previous_viewport_range = viewport.viewport_range
    local previous_visible_text_bounds = viewport.visible_text_bounds
    local request_count = 0
    local set_count = 0
    local sep = "# %%[jupynvim:cell-sep]"

    package.loaded["jupynvim.notebook"] = {
      CELL_SEP = sep,
      get = function()
        return { cells = { { cell_type = "markdown" } } }
      end,
    }
    image_backend.status = function()
      return { available = true, name = "test" }
    end
    image_backend.get = function()
      return {
        del = function() end,
        set = function()
          set_count = set_count + 1
          return set_count
        end,
      },
        "test"
    end
    worker.request_batch = function(_, callback)
      request_count = request_count + 1
      callback(nil, "unexpected render request")
    end
    viewport.viewport_range = function()
      return 0, 3
    end
    viewport.visible_text_bounds = function()
      return 1, 20
    end

    local ok, err = pcall(function()
      config.setup({ render_modes = { vim.api.nvim_get_mode().mode } })
      local buf = vim.api.nvim_create_buf(true, true)
      vim.api.nvim_set_current_buf(buf)
      vim.bo[buf].filetype = "python"
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$", "x^2", "$$" })
      vim.api.nvim_win_set_cursor(0, { 2, 0 })

      renderer.set_suppressed("cmdline", false)
      renderer.set_suppressed("floating", false)
      renderer.attach(buf)
      renderer.render(buf)

      local marks = vim.api.nvim_buf_get_extmarks(buf, config.ns, 0, -1, { details = true })
      for _, mark in ipairs(marks) do
        assert.not_equal("", mark[4].conceal)
      end
    end)

    package.loaded["jupynvim.notebook"] = previous_notebook
    worker.request_batch = previous_request_batch
    viewport.viewport_range = previous_viewport_range
    viewport.visible_text_bounds = previous_visible_text_bounds
    image_backend.status = previous_backend_status
    image_backend.get = previous_backend_get
    config.setup()

    if not ok then
      error(err)
    end
    assert.are.equal(0, request_count)
    assert.are.equal(0, set_count)
  end)

  it("defers non-incremental source rescans until equations are requested", function()
    local previous_notebook = package.loaded["jupynvim.notebook"]
    local previous_scan_ranges = detect.scan_ranges
    local scan_count = 0
    local sep = "# %%[jupynvim:cell-sep]"

    package.loaded["jupynvim.notebook"] = {
      CELL_SEP = sep,
      get = function()
        return { cells = { { cell_type = "markdown" } } }
      end,
    }
    detect.scan_ranges = function(...)
      scan_count = scan_count + 1
      return previous_scan_ranges(...)
    end

    local ok, err = pcall(function()
      local buf = vim.api.nvim_create_buf(true, true)
      vim.api.nvim_set_current_buf(buf)
      vim.bo[buf].filetype = "python"
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$", "x^2", "$$" })
      vim.api.nvim_win_set_cursor(0, { 2, 0 })

      renderer.attach(buf)
      assert.are.equal(1, scan_count)

      vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "y^2" })
      assert.are.equal(1, scan_count)

      local source = renderer.current_equation_source(buf)
      assert.is_truthy(source)
      assert.are.equal("$$\ny^2\n$$", source.text)
      assert.are.equal(2, scan_count)
    end)

    package.loaded["jupynvim.notebook"] = previous_notebook
    detect.scan_ranges = previous_scan_ranges
    config.setup()

    if not ok then
      error(err)
    end
  end)

  it("rescans when jupynvim cell metadata changes without text changes", function()
    local previous_notebook = package.loaded["jupynvim.notebook"]
    local cell_type = "markdown"
    local sep = "# %%[jupynvim:cell-sep]"

    package.loaded["jupynvim.notebook"] = {
      CELL_SEP = sep,
      get = function()
        return { cells = { { cell_type = cell_type } } }
      end,
    }

    local ok, err = pcall(function()
      local buf = vim.api.nvim_create_buf(true, true)
      vim.api.nvim_set_current_buf(buf)
      vim.bo[buf].filetype = "python"
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$", "x^2", "$$" })
      vim.api.nvim_win_set_cursor(0, { 2, 0 })

      renderer.attach(buf)
      assert.is_truthy(renderer.current_equation_source(buf))

      cell_type = "code"
      local source = renderer.current_equation_source(buf)
      assert.is_nil(source)
    end)

    package.loaded["jupynvim.notebook"] = previous_notebook
    config.setup()

    if not ok then
      error(err)
    end
  end)

  it("honors explicitly enabled jupynvim equation labels", function()
    with_jupynvim_render({ config = { render = { equation_labels = "right" } } }, function(buf)
      local marks = vim.api.nvim_buf_get_extmarks(buf, config.ns, 0, -1, { details = true })
      local found_label = false
      for _, mark in ipairs(marks) do
        if vim.deep_equal(mark[4].virt_text, { { "Eq. 1", "Comment" } }) then
          found_label = true
          break
        end
      end

      assert.is_true(found_label)

      config.setup()
      renderer.render(buf)
      marks = vim.api.nvim_buf_get_extmarks(buf, config.ns, 0, -1, { details = true })
      for _, mark in ipairs(marks) do
        assert.is_false(vim.deep_equal(mark[4].virt_text, { { "Eq. 1", "Comment" } }))
      end
    end)
  end)

  it("coalesces repeated scroll refresh requests", function()
    local previous_refresh_visible = renderer.refresh_visible
    local calls = 0
    local buf = vim.api.nvim_create_buf(true, true)

    renderer.refresh_visible = function(target)
      assert.are.equal(buf, target)
      calls = calls + 1
    end

    renderer.scroll(buf)
    renderer.scroll(buf)
    renderer.scroll(buf)
    vim.wait(100, function()
      return calls == 1
    end)
    renderer.refresh_visible = previous_refresh_visible

    assert.are.equal(1, calls)
  end)

  it("tracks dirty edits for focused equations", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buf)
    vim.bo[buf].filetype = "markdown"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$", "x^2", "$$" })
    vim.api.nvim_win_set_cursor(0, { 2, 0 })

    renderer.render(buf)
    assert.has_no.errors(function()
      renderer.on_text_changed(buf)
    end)
  end)

  it("does not repeatedly scan buffers that contain no display equations", function()
    config.setup({ render_modes = { vim.api.nvim_get_mode().mode }, render = { inline = false } })
    local previous_detect_scan = detect.scan
    local previous_backend_status = image_backend.status
    local previous_viewport_range = viewport.viewport_range
    local scan_count = 0

    detect.scan = function()
      scan_count = scan_count + 1
      return {}
    end
    image_backend.status = function()
      return { available = true, name = "test" }
    end
    viewport.viewport_range = function()
      return 0, 3
    end

    local buf = vim.api.nvim_create_buf(true, true)
    vim.api.nvim_set_current_buf(buf)
    vim.bo[buf].filetype = "markdown"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "plain text", "more text" })

    renderer.set_suppressed("cmdline", false)
    renderer.set_suppressed("floating", false)
    renderer.render(buf)
    renderer.render(buf)

    detect.scan = previous_detect_scan
    image_backend.status = previous_backend_status
    viewport.viewport_range = previous_viewport_range

    assert.are.equal(1, scan_count)
  end)

  it("renders a focused equation in normal mode on first view", function()
    config.setup({ render_modes = { vim.api.nvim_get_mode().mode } })
    local previous_backend_status = image_backend.status
    local previous_backend_get = image_backend.get
    local previous_request_batch = worker.request_batch
    local previous_viewport_range = viewport.viewport_range
    local request_count = 0

    local backend = {
      del = function() end,
      set = function()
        return 1
      end,
    }
    image_backend.status = function()
      return { available = true, name = "test" }
    end
    image_backend.get = function()
      return backend, "test"
    end
    worker.request_batch = function(items, callback)
      request_count = request_count + 1
      assert.are.equal("x^2", items[1].formula)
      callback(nil, "worker installing")
    end
    viewport.viewport_range = function()
      return 0, 3
    end

    local buf = vim.api.nvim_create_buf(true, true)
    vim.api.nvim_set_current_buf(buf)
    vim.bo[buf].filetype = "markdown"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$", "x^2", "$$" })
    vim.api.nvim_win_set_cursor(0, { 2, 0 })

    renderer.set_suppressed("cmdline", false)
    renderer.set_suppressed("floating", false)
    renderer.attach(buf)
    renderer.render(buf)

    worker.request_batch = previous_request_batch
    viewport.viewport_range = previous_viewport_range
    image_backend.status = previous_backend_status
    image_backend.get = previous_backend_get

    assert.are.equal(1, request_count)
  end)

  it("reveals rendered markdown equations when focused in normal mode", function()
    config.setup({ render_modes = { vim.api.nvim_get_mode().mode } })
    local previous_backend_status = image_backend.status
    local previous_backend_get = image_backend.get
    local previous_request_batch = worker.request_batch
    local previous_viewport_range = viewport.viewport_range
    local previous_visible_text_bounds = viewport.visible_text_bounds
    local previous_readblob = vim.fn.readblob
    local previous_screenpos = vim.fn.screenpos
    local request_count = 0
    local set_count = 0
    local del_count = 0

    image_backend.status = function()
      return { available = true, name = "test" }
    end
    image_backend.get = function()
      return {
        del = function()
          del_count = del_count + 1
        end,
        set = function()
          set_count = set_count + 1
          return set_count
        end,
      },
        "test"
    end
    worker.request_batch = function(_, callback)
      request_count = request_count + 1
      callback({
        {
          error = nil,
          result = {
            width_px = 10,
            height_px = 10,
            png_path = "/tmp/render-latex-focused-markdown-test.png",
            cache_key = "focused-markdown-test",
          },
        },
      }, nil)
    end
    viewport.viewport_range = function()
      return 0, 4
    end
    viewport.visible_text_bounds = function()
      return 1, 20
    end
    vim.fn.readblob = function()
      return "png"
    end
    vim.fn.screenpos = function()
      return { row = 1, col = 1, endcol = 1, curscol = 1 }
    end

    local ok, err = pcall(function()
      local buf = vim.api.nvim_create_buf(true, true)
      vim.api.nvim_set_current_buf(buf)
      vim.bo[buf].filetype = "markdown"
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$", "x^2", "$$", "after" })
      vim.api.nvim_win_set_cursor(0, { 4, 0 })

      renderer.set_suppressed("cmdline", false)
      renderer.set_suppressed("floating", false)
      renderer.attach(buf)
      renderer.render(buf)
      vim.wait(100, function()
        return set_count == 1
      end)

      assert.are.equal(1, set_count)
      assert.are.equal(1, request_count)
      vim.api.nvim_win_set_cursor(0, { 2, 0 })
      renderer.render(buf)

      local marks = vim.api.nvim_buf_get_extmarks(buf, config.ns, 0, -1, { details = true })
      for _, mark in ipairs(marks) do
        assert.is_nil(mark[4].conceal)
      end
    end)

    worker.request_batch = previous_request_batch
    viewport.viewport_range = previous_viewport_range
    viewport.visible_text_bounds = previous_visible_text_bounds
    image_backend.status = previous_backend_status
    image_backend.get = previous_backend_get
    vim.fn.readblob = previous_readblob
    vim.fn.screenpos = previous_screenpos
    config.setup()

    if not ok then
      error(err)
    end
    assert.are.equal(1, request_count)
    assert.is_true(del_count > 0)
  end)

  it("reveals rendered custom-source equations when focused in normal mode", function()
    config.setup({ render_modes = { vim.api.nvim_get_mode().mode } })
    local previous_backend_status = image_backend.status
    local previous_backend_get = image_backend.get
    local previous_request_batch = worker.request_batch
    local previous_viewport_range = viewport.viewport_range
    local previous_visible_text_bounds = viewport.visible_text_bounds
    local previous_readblob = vim.fn.readblob
    local previous_screenpos = vim.fn.screenpos
    local request_count = 0
    local set_count = 0
    local del_count = 0

    image_backend.status = function()
      return { available = true, name = "test" }
    end
    image_backend.get = function()
      return {
        del = function()
          del_count = del_count + 1
        end,
        set = function()
          set_count = set_count + 1
          return set_count
        end,
      },
        "test"
    end
    worker.request_batch = function(_, callback)
      request_count = request_count + 1
      callback({
        {
          error = nil,
          result = {
            width_px = 10,
            height_px = 10,
            png_path = "/tmp/render-latex-focused-source-test.png",
            cache_key = "focused-source-test",
          },
        },
      }, nil)
    end
    viewport.viewport_range = function()
      return 0, 4
    end
    viewport.visible_text_bounds = function()
      return 1, 20
    end
    vim.fn.readblob = function()
      return "png"
    end
    vim.fn.screenpos = function()
      return { row = 1, col = 1, endcol = 1, curscol = 1 }
    end

    local buf = vim.api.nvim_create_buf(true, true)
    vim.b[buf].render_latex_focus_source_test = true
    sources.register({
      name = "focus-source-test",
      attach = function(target)
        return target == buf and vim.b[target].render_latex_focus_source_test == true
      end,
      display_equations = function()
        return {
          {
            key = "custom:0:2",
            start_row = 0,
            end_row = 2,
            text = "x^2",
            quoted = false,
          },
        }
      end,
    })

    local ok, err = pcall(function()
      vim.api.nvim_set_current_buf(buf)
      vim.bo[buf].filetype = "text"
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$", "x^2", "$$", "after" })
      vim.api.nvim_win_set_cursor(0, { 4, 0 })

      renderer.set_suppressed("cmdline", false)
      renderer.set_suppressed("floating", false)
      renderer.attach(buf)
      renderer.render(buf)
      vim.wait(100, function()
        return set_count == 1
      end)

      assert.are.equal(1, set_count)
      assert.are.equal(1, request_count)
      vim.api.nvim_win_set_cursor(0, { 2, 0 })
      renderer.render(buf)

      local marks = vim.api.nvim_buf_get_extmarks(buf, config.ns, 0, -1, { details = true })
      for _, mark in ipairs(marks) do
        assert.is_nil(mark[4].conceal)
      end
    end)

    vim.b[buf].render_latex_focus_source_test = false
    worker.request_batch = previous_request_batch
    viewport.viewport_range = previous_viewport_range
    viewport.visible_text_bounds = previous_visible_text_bounds
    image_backend.status = previous_backend_status
    image_backend.get = previous_backend_get
    vim.fn.readblob = previous_readblob
    vim.fn.screenpos = previous_screenpos
    config.setup()

    if not ok then
      error(err)
    end
    assert.are.equal(1, request_count)
    assert.is_true(del_count > 0)
  end)

  it("does not reuse stale metadata after clearing dirty focused equations", function()
    config.setup({ render_modes = { vim.api.nvim_get_mode().mode } })
    local previous_backend_status = image_backend.status
    local previous_backend_get = image_backend.get
    local previous_request_batch = worker.request_batch
    local previous_viewport_range = viewport.viewport_range
    local previous_visible_text_bounds = viewport.visible_text_bounds
    local previous_readblob = vim.fn.readblob
    local previous_screenpos = vim.fn.screenpos
    local request_count = 0
    local requested = {}
    local set_count = 0

    image_backend.status = function()
      return { available = true, name = "test" }
    end
    image_backend.get = function()
      return {
        del = function() end,
        set = function()
          set_count = set_count + 1
          return set_count
        end,
      },
        "test"
    end
    worker.request_batch = function(items, callback)
      request_count = request_count + 1
      requested[#requested + 1] = items[1].formula
      callback({
        {
          error = nil,
          result = {
            width_px = 10,
            height_px = 10,
            png_path = "/tmp/render-latex-stale-focus-test.png",
            cache_key = "stale-focus-test-" .. request_count,
          },
        },
      }, nil)
    end
    viewport.viewport_range = function()
      return 0, 4
    end
    viewport.visible_text_bounds = function()
      return 1, 20
    end
    vim.fn.readblob = function()
      return "png"
    end
    vim.fn.screenpos = function()
      return { row = 1, col = 1, endcol = 1, curscol = 1 }
    end

    local ok, err = pcall(function()
      local buf = vim.api.nvim_create_buf(true, true)
      vim.api.nvim_set_current_buf(buf)
      vim.bo[buf].filetype = "markdown"
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$", "x^2", "$$", "after" })
      vim.api.nvim_win_set_cursor(0, { 4, 0 })

      renderer.set_suppressed("cmdline", false)
      renderer.set_suppressed("floating", false)
      renderer.attach(buf)
      renderer.render(buf)
      vim.wait(100, function()
        return set_count == 1
      end)

      vim.api.nvim_win_set_cursor(0, { 2, 0 })
      renderer.render(buf)
      vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "y^2" })
      renderer.on_text_changed(buf, false)
      renderer.clear_all()

      vim.api.nvim_win_set_cursor(0, { 4, 0 })
      renderer.render(buf)
      vim.wait(100, function()
        return set_count == 2
      end)
    end)

    worker.request_batch = previous_request_batch
    viewport.viewport_range = previous_viewport_range
    viewport.visible_text_bounds = previous_visible_text_bounds
    image_backend.status = previous_backend_status
    image_backend.get = previous_backend_get
    vim.fn.readblob = previous_readblob
    vim.fn.screenpos = previous_screenpos
    config.setup()

    if not ok then
      error(err)
    end
    assert.are.equal(2, request_count)
    assert.are.same({ "x^2", "y^2" }, requested)
  end)

  it("shows a live preview below focused equations while editing", function()
    config.setup({ render_modes = { "i" } })
    local previous_get_mode = vim.api.nvim_get_mode
    local previous_backend_status = image_backend.status
    local previous_backend_get = image_backend.get
    local previous_request_batch = worker.request_batch
    local previous_viewport_range = viewport.viewport_range
    local previous_visible_text_bounds = viewport.visible_text_bounds
    local previous_readblob = vim.fn.readblob
    local previous_screenpos = vim.fn.screenpos
    local request_count = 0
    local requested = {}
    local set_count = 0

    vim.api.nvim_get_mode = function()
      return { mode = "i", blocking = false }
    end
    image_backend.status = function()
      return { available = true, name = "test" }
    end
    image_backend.get = function()
      return {
        del = function() end,
        set = function()
          set_count = set_count + 1
          return set_count
        end,
      },
        "test"
    end
    worker.request_batch = function(items, callback)
      request_count = request_count + 1
      requested[#requested + 1] = items[1].formula
      callback({
        {
          error = nil,
          result = {
            width_px = 10,
            height_px = 10,
            png_path = "/tmp/render-latex-live-preview-test.png",
            cache_key = "live-preview-test-" .. request_count,
          },
        },
      }, nil)
    end
    viewport.viewport_range = function()
      return 0, 4
    end
    viewport.visible_text_bounds = function()
      return 1, 20
    end
    vim.fn.readblob = function()
      return "png"
    end
    vim.fn.screenpos = function(_, line)
      return { row = line, col = 1, endcol = 1, curscol = 1 }
    end

    local ok, err = pcall(function()
      local buf = vim.api.nvim_create_buf(true, true)
      vim.api.nvim_set_current_buf(buf)
      vim.bo[buf].filetype = "markdown"
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$", "x^2", "$$", "after" })
      vim.api.nvim_win_set_cursor(0, { 4, 0 })

      renderer.set_suppressed("cmdline", false)
      renderer.set_suppressed("floating", false)
      renderer.attach(buf)
      renderer.render(buf)
      vim.wait(100, function()
        return set_count == 1
      end)

      vim.api.nvim_win_set_cursor(0, { 2, 0 })
      renderer.render(buf)
      vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "y^2" })
      renderer.on_text_changed(buf, false)
      renderer.render(buf)
      local preview_found = vim.wait(1000, function()
        local marks = vim.api.nvim_buf_get_extmarks(buf, config.ns, 0, -1, { details = true })
        for _, mark in ipairs(marks) do
          if mark[4].virt_lines ~= nil then
            return true
          end
        end
        return false
      end)
      assert.is_true(preview_found)

      local marks = vim.api.nvim_buf_get_extmarks(buf, config.ns, 0, -1, { details = true })
      for _, mark in ipairs(marks) do
        if mark[4].virt_lines ~= nil then
          assert.is_nil(mark[4].conceal)
          break
        end
      end
    end)

    vim.api.nvim_get_mode = previous_get_mode
    worker.request_batch = previous_request_batch
    viewport.viewport_range = previous_viewport_range
    viewport.visible_text_bounds = previous_visible_text_bounds
    image_backend.status = previous_backend_status
    image_backend.get = previous_backend_get
    vim.fn.readblob = previous_readblob
    vim.fn.screenpos = previous_screenpos
    config.setup()

    if not ok then
      error(err)
    end
    assert.are.equal(2, request_count)
    assert.are.same({ "x^2", "y^2" }, requested)
  end)

  it("keeps stale live previews visible while rerendering edits", function()
    config.setup({ render_modes = { "i" } })
    local previous_get_mode = vim.api.nvim_get_mode
    local previous_backend_status = image_backend.status
    local previous_backend_get = image_backend.get
    local previous_request_batch = worker.request_batch
    local previous_viewport_range = viewport.viewport_range
    local previous_visible_text_bounds = viewport.visible_text_bounds
    local previous_readblob = vim.fn.readblob
    local previous_screenpos = vim.fn.screenpos
    local callbacks = {}
    local requested = {}
    local set_count = 0
    local del_count = 0

    vim.api.nvim_get_mode = function()
      return { mode = "i", blocking = false }
    end
    image_backend.status = function()
      return { available = true, name = "test" }
    end
    image_backend.get = function()
      return {
        del = function()
          del_count = del_count + 1
        end,
        set = function()
          set_count = set_count + 1
          return set_count
        end,
      },
        "test"
    end
    worker.request_batch = function(items, callback)
      requested[#requested + 1] = items[1].formula
      callbacks[#callbacks + 1] = callback
    end
    viewport.viewport_range = function()
      return 0, 4
    end
    viewport.visible_text_bounds = function()
      return 1, 20
    end
    vim.fn.readblob = function()
      return "png"
    end
    vim.fn.screenpos = function(_, line)
      return { row = line, col = 1, endcol = 1, curscol = 1 }
    end

    local ok, err = pcall(function()
      local buf = vim.api.nvim_create_buf(true, true)
      vim.api.nvim_set_current_buf(buf)
      vim.bo[buf].filetype = "markdown"
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$", "x^2", "$$", "after" })
      vim.api.nvim_win_set_cursor(0, { 2, 0 })

      renderer.set_suppressed("cmdline", false)
      renderer.set_suppressed("floating", false)
      renderer.attach(buf)
      renderer.render(buf)
      assert.are.equal(1, #callbacks)
      callbacks[1]({
        {
          error = nil,
          result = {
            width_px = 10,
            height_px = 10,
            png_path = "/tmp/render-latex-stale-live-preview-test.png",
            cache_key = "stale-live-preview-test",
          },
        },
      }, nil)
      vim.wait(100, function()
        return set_count == 1
      end)
      del_count = 0

      vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "y^2" })
      renderer.on_text_changed(buf, false)
      renderer.render(buf)

      assert.are.equal(2, #callbacks)
      assert.are.equal(1, set_count)
      assert.are.equal(0, del_count)
      assert.are.same({ "x^2", "y^2" }, requested)
    end)

    vim.api.nvim_get_mode = previous_get_mode
    worker.request_batch = previous_request_batch
    viewport.viewport_range = previous_viewport_range
    viewport.visible_text_bounds = previous_visible_text_bounds
    image_backend.status = previous_backend_status
    image_backend.get = previous_backend_get
    vim.fn.readblob = previous_readblob
    vim.fn.screenpos = previous_screenpos
    config.setup()

    if not ok then
      error(err)
    end
  end)

  it("can inspect and toggle the current equation", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buf)
    vim.bo[buf].filetype = "markdown"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$", "x^2", "$$" })
    vim.api.nvim_win_set_cursor(0, { 2, 0 })

    renderer.attach(buf)
    renderer.render(buf)

    local equation = renderer.current_equation(buf)
    assert.is_truthy(equation)

    local debug_info = renderer.debug_current(buf)
    assert.is_truthy(debug_info)

    local ok, toggled = renderer.toggle_current(buf)
    assert.is_true(ok)
    assert.is_true(toggled)

    ok = renderer.rerender_current(buf)
    assert.is_true(ok)
  end)

  it("can return the current equation source", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buf)
    vim.bo[buf].filetype = "markdown"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$", "x^2", "$$" })
    vim.api.nvim_win_set_cursor(0, { 2, 0 })

    renderer.attach(buf)
    local source = renderer.current_equation_source(buf)
    assert.is_truthy(source)
    assert.are.equal("$$\nx^2\n$$", source.text)
  end)

  it("tracks suppression state", function()
    renderer.set_suppressed("cmdline", true)
    local state = renderer.suppression_status()
    assert.is_true(state.cmdline)
    renderer.set_suppressed("cmdline", false)
  end)

  it("does not repeatedly clear images when suppression state is unchanged", function()
    local previous_backend_get = image_backend.get
    local delete_count = 0

    image_backend.get = function()
      return {
        del = function()
          delete_count = delete_count + 1
        end,
      },
        "test"
    end

    renderer.set_suppressed("floating", false)
    renderer.set_suppressed("floating", true)
    renderer.set_suppressed("floating", true)
    renderer.set_suppressed("floating", false)
    image_backend.get = previous_backend_get

    assert.are.equal(1, delete_count)
  end)

  it("requests equation renders while floating windows are suppressed", function()
    config.setup({ render_modes = { vim.api.nvim_get_mode().mode } })
    local previous_backend_status = image_backend.status
    local previous_backend_get = image_backend.get
    local previous_request_batch = worker.request_batch
    local previous_viewport_range = viewport.viewport_range
    local request_count = 0
    local requested_items

    local backend = {
      del = function() end,
      set = function()
        return 1
      end,
    }
    image_backend.status = function()
      return { available = true, name = "test" }
    end
    image_backend.get = function()
      return backend, "test"
    end
    worker.request_batch = function(items, callback)
      request_count = request_count + 1
      requested_items = items
      callback(nil, "worker installing")
    end
    viewport.viewport_range = function()
      return 0, 3
    end

    local buf = vim.api.nvim_create_buf(true, true)
    vim.api.nvim_set_current_buf(buf)
    vim.bo[buf].filetype = "markdown"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$", "x^2", "$$", "after" })
    vim.api.nvim_win_set_cursor(0, { 4, 0 })

    renderer.set_suppressed("cmdline", false)
    renderer.set_suppressed("floating", true)
    renderer.attach(buf)
    renderer.render(buf)
    renderer.set_suppressed("floating", false)

    worker.request_batch = previous_request_batch
    viewport.viewport_range = previous_viewport_range
    image_backend.status = previous_backend_status
    image_backend.get = previous_backend_get

    assert.are.equal(1, request_count)
    assert.are.equal(1, #requested_items)
    assert.are.equal("x^2", requested_items[1].formula)
  end)

  it("does not place existing equation images while floating windows are suppressed", function()
    config.setup({ render_modes = { vim.api.nvim_get_mode().mode } })
    local previous_backend_status = image_backend.status
    local previous_backend_get = image_backend.get
    local previous_request_batch = worker.request_batch
    local previous_detect_scan = detect.scan
    local previous_viewport_range = viewport.viewport_range
    local previous_visible_text_bounds = viewport.visible_text_bounds
    local previous_readblob = vim.fn.readblob
    local set_count = 0
    local del_count = 0

    local backend = {
      del = function()
        del_count = del_count + 1
      end,
      set = function()
        set_count = set_count + 1
        return set_count
      end,
    }
    image_backend.status = function()
      return { available = true, name = "test" }
    end
    image_backend.get = function()
      return backend, "test"
    end
    worker.request_batch = function(_, callback)
      callback({
        {
          error = nil,
          result = {
            width_px = 10,
            height_px = 10,
            png_path = "/tmp/render-latex-floating-refresh-test.png",
            cache_key = "floating-refresh-test",
          },
        },
      }, nil)
    end
    detect.scan = function()
      return {
        {
          key = "display:1:3",
          start_row = 0,
          end_row = 2,
          text = "x^2",
          quoted = false,
        },
      }
    end
    viewport.viewport_range = function()
      return 0, 3
    end
    viewport.visible_text_bounds = function()
      return 1, 20
    end
    vim.fn.readblob = function()
      return "png"
    end

    local buf = vim.api.nvim_create_buf(true, true)
    vim.api.nvim_set_current_buf(buf)
    vim.bo[buf].filetype = "markdown"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$", "x^2", "$$", "after" })
    vim.api.nvim_win_set_cursor(0, { 4, 0 })

    renderer.set_suppressed("cmdline", false)
    renderer.set_suppressed("floating", false)
    renderer.attach(buf)
    renderer.render(buf)
    vim.wait(100, function()
      return set_count == 1
    end)

    set_count = 0
    del_count = 0
    renderer.set_suppressed("floating", true)
    renderer.refresh_visible(buf)
    renderer.set_suppressed("floating", false)

    worker.request_batch = previous_request_batch
    detect.scan = previous_detect_scan
    viewport.viewport_range = previous_viewport_range
    viewport.visible_text_bounds = previous_visible_text_bounds
    image_backend.status = previous_backend_status
    image_backend.get = previous_backend_get
    vim.fn.readblob = previous_readblob

    assert.are.equal(0, set_count)
    assert.is_true(del_count > 0)
  end)

  it("preserves equation state in unsupported transient modes", function()
    config.setup({ render_modes = { "__never__" } })
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buf)
    vim.bo[buf].filetype = "markdown"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$", "x^2", "$$" })
    vim.api.nvim_win_set_cursor(0, { 2, 0 })

    renderer.attach(buf)
    local ok, toggled = renderer.toggle_current(buf)
    assert.is_true(ok)
    assert.is_true(toggled)

    renderer.render(buf)
    local debug_info = renderer.debug_current(buf)

    assert.is_truthy(debug_info)
    assert.is_true(debug_info.manual_raw)
  end)

  it("does not repeatedly request failed equation renders", function()
    config.setup({ render_modes = { vim.api.nvim_get_mode().mode } })
    local previous_img = vim.ui.img
    local previous_backend_status = image_backend.status
    local previous_request_batch = worker.request_batch
    local previous_warn = util.warn
    local request_count = 0
    local warn_count = 0

    vim.ui.img = {
      set = function()
        return 1
      end,
      del = function() end,
    }
    image_backend.status = function()
      return { available = true, name = "test" }
    end
    worker.request_batch = function(_, callback)
      request_count = request_count + 1
      callback({ { error = { message = "parse error" }, result = nil } }, nil)
    end
    util.warn = function()
      warn_count = warn_count + 1
    end

    local buf = vim.api.nvim_create_buf(true, true)
    vim.api.nvim_set_current_buf(buf)
    vim.bo[buf].filetype = "markdown"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$", "\\bad", "$$", "after" })
    vim.api.nvim_win_set_cursor(0, { 4, 0 })

    renderer.set_suppressed("cmdline", false)
    renderer.set_suppressed("floating", false)
    renderer.attach(buf)
    renderer.render(buf)
    renderer.render(buf)

    worker.request_batch = previous_request_batch
    image_backend.status = previous_backend_status
    util.warn = previous_warn
    vim.ui.img = previous_img

    assert.are.equal(1, request_count)
    assert.are.equal(1, warn_count)
  end)
end)

describe("render_latex.viewport", function()
  it("computes each window range once when filtering visible equations", function()
    local previous_tabpage_list_wins = vim.api.nvim_tabpage_list_wins
    local previous_win_is_valid = vim.api.nvim_win_is_valid
    local previous_win_get_config = vim.api.nvim_win_get_config
    local previous_win_get_buf = vim.api.nvim_win_get_buf
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "one", "two", "three" })
    vim.api.nvim_tabpage_list_wins = function()
      return { 101 }
    end
    vim.api.nvim_win_is_valid = function(winid)
      return winid == 101
    end
    vim.api.nvim_win_get_config = function()
      return { relative = "" }
    end
    vim.api.nvim_win_get_buf = function()
      return buf
    end

    local previous_viewport_range = viewport.viewport_range
    local calls = 0
    viewport.viewport_range = function()
      calls = calls + 1
      return 0, 1
    end

    local ok, ranges = pcall(viewport.viewport_ranges, buf, {}, 0)
    viewport.viewport_range = previous_viewport_range
    vim.api.nvim_tabpage_list_wins = previous_tabpage_list_wins
    vim.api.nvim_win_is_valid = previous_win_is_valid
    vim.api.nvim_win_get_config = previous_win_get_config
    vim.api.nvim_win_get_buf = previous_win_get_buf

    assert.is_true(ok)
    assert.are.equal(1, calls)
    assert.are.equal(1, #ranges)
    assert.are.same({ top = 0, bottom = 1 }, ranges[1])
  end)

  it("hides equations inside closed folds from visible equation filtering", function()
    local previous_tabpage_list_wins = vim.api.nvim_tabpage_list_wins
    local previous_win_is_valid = vim.api.nvim_win_is_valid
    local previous_win_get_config = vim.api.nvim_win_get_config
    local previous_win_get_buf = vim.api.nvim_win_get_buf
    local previous_viewport_range = viewport.viewport_range
    local previous_fold_closed = viewport.fold_closed
    local buf = vim.api.nvim_create_buf(false, true)

    vim.api.nvim_tabpage_list_wins = function()
      return { 101 }
    end
    vim.api.nvim_win_is_valid = function(winid)
      return winid == 101
    end
    vim.api.nvim_win_get_config = function()
      return { relative = "" }
    end
    vim.api.nvim_win_get_buf = function()
      return buf
    end
    viewport.viewport_range = function()
      return 0, 10
    end
    viewport.fold_closed = function(equation)
      return equation.key == "folded"
    end

    local visible = viewport.visible_equations(buf, {
      { start_row = 1, end_row = 3, key = "folded" },
      { start_row = 5, end_row = 6, key = "visible" },
    }, {}, 0)

    vim.api.nvim_tabpage_list_wins = previous_tabpage_list_wins
    vim.api.nvim_win_is_valid = previous_win_is_valid
    vim.api.nvim_win_get_config = previous_win_get_config
    vim.api.nvim_win_get_buf = previous_win_get_buf
    viewport.viewport_range = previous_viewport_range
    viewport.fold_closed = previous_fold_closed

    assert.are.equal(1, #visible)
    assert.are.equal("visible", visible[1].key)
  end)
end)
