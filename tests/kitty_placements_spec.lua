---@module 'luassert'

describe("render_latex.kitty_placements", function()
  local kitty
  local sent
  local previous_send
  local previous_tmux
  local previous_status
  local previous_termguicolors
  local capabilities = require("render_latex.graphics_capabilities")
  local status
  local buf
  local ns = vim.api.nvim_create_namespace("render-latex-kitty-anchors")

  before_each(function()
    previous_send = vim.api.nvim_ui_send
    previous_tmux = vim.env.TMUX
    previous_status = capabilities.supports
    previous_termguicolors = vim.o.termguicolors
    vim.o.termguicolors = true
    status = { placeholders = "unknown", relative = "unknown", transient = "unknown" }
    capabilities.supports = function(feature)
      return status[feature] == "supported"
    end
    sent = {}
    vim.env.TMUX = nil
    vim.api.nvim_ui_send = function(sequence)
      sent[#sent + 1] = sequence
    end
    kitty = require("render_latex.image_backends.kitty")
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$", "x^2", "$$" })
  end)

  after_each(function()
    kitty.del(math.huge)
    if vim.api.nvim_buf_is_valid(buf) then
      vim.api.nvim_buf_delete(buf, { force = true })
    end
    vim.api.nvim_ui_send = previous_send
    vim.env.TMUX = previous_tmux
    capabilities.supports = previous_status
    vim.o.termguicolors = previous_termguicolors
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
      anchor_offset = 3,
    }
  end

  it("uses absolute placement when optional capabilities are unknown or rejected", function()
    local id = kitty.set("png", opts())
    assert.is_nil(table.concat(sent):find("U=1", 1, true))
    assert.are.equal(0, #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}))
    status.placeholders, status.relative = "unsupported", "supported"
    kitty.set(id, opts())
    assert.is_nil(table.concat(sent):find("U=1", 1, true))
  end)

  it("anchors relative images with extmarks without editing source", function()
    status.placeholders, status.relative = "supported", "supported"
    local id = kitty.set("png", opts())
    local output = table.concat(sent)
    assert.is_truthy(output:find("U=1", 1, true))
    assert.is_truthy(output:find("P=", 1, true))
    assert.is_truthy(output:find("H=3", 1, true))
    local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {})
    assert.are.equal(1, #marks)
    assert.are.same({ "$$", "x^2", "$$" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "new line" })
    assert.are.equal(1, vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {})[1][2])
    kitty.del(id)
    assert.are.equal(0, #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}))
    assert.is_nil(kitty.get(id))
  end)

  it("cleans up anchors when returning to absolute placement", function()
    status.placeholders, status.relative = "supported", "supported"
    local id = kitty.set("png", opts())
    sent = {}
    kitty.set(id, { anchor_buf = false })
    assert.is_truthy(sent[1]:find("a=p", 1, true))
    assert.is_truthy(sent[2]:find("d=I", 1, true))
    assert.are.equal(0, #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}))
    assert.is_false(kitty.get(id).anchor_buf)
  end)

  it("cleans up after the anchor buffer is deleted", function()
    status.placeholders, status.relative = "supported", "supported"
    local id = kitty.set("png", opts())
    vim.api.nvim_buf_delete(buf, { force = true })
    assert.is_true(kitty.del(id))
    assert.is_nil(kitty.get(id))
  end)

  it("cleans up a failed upgrade from absolute to anchored placement", function()
    local id = kitty.set("png", { anchor_buf = false })
    status.placeholders, status.relative = "supported", "supported"
    local invalid = opts()
    invalid.anchor_row = 100
    assert.is_false(pcall(kitty.set, id, invalid))
    assert.is_true(kitty.del(id))
    assert.is_nil(kitty.get(id))
    assert.are.equal(0, #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}))
  end)

  it("releases local placement state even when terminal deletion fails", function()
    status.placeholders, status.relative = "supported", "supported"
    local id = kitty.set("png", opts())
    local send = vim.api.nvim_ui_send
    vim.api.nvim_ui_send = function()
      error("terminal disconnected")
    end
    local ok = pcall(kitty.del, id)
    vim.api.nvim_ui_send = send
    assert.is_false(ok)
    assert.is_nil(kitty.get(id))
    assert.are.equal(0, #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}))
    assert.is_false(kitty.del(id))
  end)

  it("releases every owned placement when bulk terminal deletion fails", function()
    status.placeholders, status.relative = "supported", "supported"
    local first = kitty.set("png", opts())
    local second = kitty.set("png", opts())
    local send = vim.api.nvim_ui_send
    vim.api.nvim_ui_send = function()
      error("terminal disconnected")
    end
    local ok = pcall(kitty.del, math.huge)
    vim.api.nvim_ui_send = send
    assert.is_false(ok)
    assert.is_nil(kitty.get(first))
    assert.is_nil(kitty.get(second))
    assert.are.equal(0, #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}))
  end)

  it("keeps anchors independent for different windows", function()
    status.placeholders, status.relative = "supported", "supported"
    local first_opts = opts()
    local first = kitty.set("png", first_opts)
    local second_opts = opts()
    second_opts.anchor_win = first_opts.anchor_win + 1
    local second = kitty.set("png", second_opts)
    assert.are.equal(2, #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}))
    kitty.del(first)
    assert.are.equal(1, #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}))
    assert.is_truthy(kitty.get(second))
  end)

  it("moves with text without sending placement commands for vertical scrolling", function()
    status.placeholders, status.relative = "supported", "supported"
    local id = kitty.set("png", opts())
    sent = {}
    kitty.set(id, { row = 8 })
    assert.are.equal(0, #sent)
    assert.are.equal(8, kitty.get(id).row)
  end)

  it("requires true color for placeholder image ids", function()
    status.placeholders, status.relative = "supported", "supported"
    vim.o.termguicolors = false
    kitty.set("png", opts())
    assert.are.equal(0, #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}))
  end)

  it("limits transient hints to confirmed short-lived images", function()
    kitty.set("preview", { transient = true })
    assert.is_nil(table.concat(sent):find("N=1", 1, true))
    sent = {}
    status.transient = "supported"
    kitty.set("preview", { transient = true })
    assert.is_truthy(sent[1]:find("N=1", 1, true))
    sent = {}
    kitty.set("regular", {})
    assert.is_nil(table.concat(sent):find("N=1", 1, true))
  end)

  it("deletes only owned images and frees their data", function()
    kitty.set("one", {})
    kitty.set("two", {})
    sent = {}
    assert.is_true(kitty.del(math.huge))
    assert.are.equal(2, #sent)
    for _, sequence in ipairs(sent) do
      assert.is_truthy(sequence:find("d=I", 1, true))
      assert.is_truthy(sequence:find("i=", 1, true))
      assert.is_nil(sequence:find("d=A", 1, true))
    end
    assert.is_false(kitty.del(math.huge))
  end)
end)
