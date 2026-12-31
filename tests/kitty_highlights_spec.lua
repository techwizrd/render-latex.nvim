---@module 'luassert'

describe("render_latex.kitty_highlights", function()
  local kitty
  local buf
  local previous_send
  local previous_tmux
  local previous_truecolor
  local previous_supports
  local previous_highlights
  local sends
  local capabilities = require("render_latex.graphics_capabilities")

  local function highlights()
    local result = {}
    for _, name in ipairs(vim.fn.getcompletion("RenderLatexAnchor", "highlight")) do
      result[name] = vim.api.nvim_get_hl(0, { name = name })
    end
    return result
  end

  local function active_highlights()
    local result = {}
    for name, attrs in pairs(highlights()) do
      if attrs.fg ~= nil then
        result[name] = attrs.fg
      end
    end
    return result
  end

  before_each(function()
    previous_send = vim.api.nvim_ui_send
    previous_tmux = vim.env.TMUX
    previous_truecolor = vim.o.termguicolors
    previous_supports = capabilities.supports
    previous_highlights = highlights()
    vim.env.TMUX = nil
    vim.o.termguicolors = true
    sends = 0
    vim.api.nvim_ui_send = function()
      sends = sends + 1
    end
    capabilities.supports = function()
      return true
    end
    kitty = require("render_latex.image_backends.kitty")
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$", "x", "$$" })
  end)

  after_each(function()
    vim.api.nvim_ui_send = function() end
    kitty.del(math.huge)
    vim.api.nvim_buf_delete(buf, { force = true })
    for name in pairs(highlights()) do
      vim.api.nvim_set_hl(0, name, previous_highlights[name] or {})
    end
    vim.api.nvim_ui_send = previous_send
    vim.env.TMUX = previous_tmux
    vim.o.termguicolors = previous_truecolor
    capabilities.supports = previous_supports
  end)

  local function opts()
    return {
      row = 1,
      col = 1,
      width = 2,
      height = 2,
      anchor_buf = buf,
      anchor_win = vim.api.nvim_get_current_win(),
      anchor_row = 0,
      anchor_offset = 0,
    }
  end

  it("bounds highlight names during repeated anchor creation and deletion", function()
    local before = vim.tbl_count(highlights())
    for _ = 1, 200 do
      local id = kitty.set("png", opts())
      kitty.del(id)
    end
    assert.is_true(vim.tbl_count(highlights()) <= before + 1)
    assert.are.equal(0, vim.tbl_count(active_highlights()))
  end)

  it("reuses freed names without changing another live anchor's color", function()
    local before = vim.tbl_count(highlights())
    local first = kitty.set("png", opts())
    local first_name, first_color = next(active_highlights())
    local second = kitty.set("png", opts())
    local second_name, second_color
    for name, color in pairs(active_highlights()) do
      if name ~= first_name then
        second_name, second_color = name, color
      end
    end
    assert.is_truthy(second_name)
    kitty.del(first)
    local third = kitty.set("png", opts())
    local active = active_highlights()
    assert.are.equal(2, vim.tbl_count(active))
    assert.are.equal(second_color, active[second_name])
    assert.is_truthy(active[first_name])
    assert.are_not.equal(first_color, active[first_name])
    assert.is_true(vim.tbl_count(highlights()) <= before + 2)
    kitty.del(second)
    kitty.del(third)
  end)

  it("recycles highlights when an image switches to absolute placement", function()
    local before = vim.tbl_count(highlights())
    local id = kitty.set("png", opts())
    for _ = 1, 200 do
      kitty.set(id, { anchor_buf = false })
      assert.are.equal(0, vim.tbl_count(active_highlights()))
      kitty.set(id, opts())
      assert.are.equal(1, vim.tbl_count(active_highlights()))
    end
    assert.is_true(vim.tbl_count(highlights()) <= before + 1)
    kitty.del(id)
  end)

  it("recycles highlights after failed anchor placement", function()
    local before = vim.tbl_count(highlights())
    for _ = 1, 200 do
      local invalid = opts()
      invalid.anchor_row = -1
      assert.is_false(pcall(kitty.set, "png", invalid))
    end
    assert.is_true(vim.tbl_count(highlights()) <= before + 1)
    assert.are.equal(0, vim.tbl_count(active_highlights()))
    local id = kitty.set("png", opts())
    local other = kitty.set("png", opts())
    assert.are.equal(2, vim.tbl_count(active_highlights()))
    kitty.del(id)
    assert.are.equal(1, vim.tbl_count(active_highlights()))
    kitty.del(other)
    assert.are.equal(0, vim.tbl_count(active_highlights()))
  end)

  it("recycles highlights even when transport cleanup fails", function()
    local before = vim.tbl_count(highlights())
    for _ = 1, 200 do
      local broken = false
      vim.api.nvim_ui_send = function(sequence)
        broken = broken or sequence:find("f=32", 1, true) ~= nil
        if broken then
          error("simulated transport failure")
        end
      end
      local ok, err = pcall(kitty.set, "png", opts())
      vim.api.nvim_ui_send = function() end
      assert.is_false(ok)
      assert.is_truthy(tostring(err):find("simulated transport failure", 1, true))
    end
    assert.is_true(vim.tbl_count(highlights()) <= before + 1)
    assert.are.equal(0, vim.tbl_count(active_highlights()))
    assert.is_false(kitty.del(math.huge))
    local first = kitty.set("png", opts())
    local second = kitty.set("png", opts())
    assert.are.equal(2, vim.tbl_count(active_highlights()))
    kitty.del(first)
    assert.is_false(kitty.del(first))
    assert.are.equal(1, vim.tbl_count(active_highlights()))
    kitty.del(second)
    assert.are.equal(0, vim.tbl_count(active_highlights()))
  end)

  local function change_theme()
    for name in pairs(active_highlights()) do
      vim.api.nvim_set_hl(0, name, {})
    end
    vim.api.nvim_exec_autocmds("ColorScheme", { pattern = "render-latex-test" })
  end

  it("restores active anchor colors without retransmitting images", function()
    local id = kitty.set("png", opts())
    local expected = active_highlights()
    local before_names = vim.tbl_count(highlights())
    local before_sends = sends
    local ns = vim.api.nvim_create_namespace("render-latex-kitty-anchors")
    local before_marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {})
    change_theme()
    assert.are.same(expected, active_highlights())
    for name in pairs(expected) do
      assert.is_true(vim.api.nvim_get_hl(0, { name = name }).nocombine)
    end
    assert.are.equal(before_names, vim.tbl_count(highlights()))
    assert.are.equal(before_sends, sends)
    assert.are.same(before_marks, vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}))
    assert.is_truthy(kitty.get(id))
  end)

  it("restores different anchor colors independently across windows", function()
    kitty.set("png", opts())
    local other = opts()
    other.anchor_win = other.anchor_win + 1
    kitty.set("png", other)
    local expected = active_highlights()
    assert.are.equal(2, vim.tbl_count(expected))
    change_theme()
    assert.are.same(expected, active_highlights())
  end)

  it("does not revive freed highlight slots after a theme change", function()
    local first = kitty.set("png", opts())
    local freed_name = next(active_highlights())
    kitty.set("png", opts())
    kitty.set(first, { anchor_buf = false })
    local expected = active_highlights()
    assert.are.equal(1, vim.tbl_count(expected))
    change_theme()
    assert.are.same(expected, active_highlights())
    assert.is_nil(vim.api.nvim_get_hl(0, { name = freed_name }).fg)
    kitty.del(math.huge)
    change_theme()
    assert.are.equal(0, vim.tbl_count(active_highlights()))
  end)

  it("restores the current color of a reused highlight slot", function()
    local first = kitty.set("png", opts())
    local name, original_color = next(active_highlights())
    kitty.del(first)
    kitty.set("png", opts())
    local expected = active_highlights()
    assert.are_not.equal(original_color, expected[name])
    for _ = 1, 3 do
      change_theme()
      assert.are.same(expected, active_highlights())
    end
  end)

  it("does nothing to highlights or protocol state for absolute images", function()
    kitty.set("png", { row = 1, col = 1 })
    local before = highlights()
    local before_sends = sends
    change_theme()
    assert.are.same(before, highlights())
    assert.are.equal(before_sends, sends)
  end)
end)
