---@module 'luassert'

describe("render_latex.kitty_ids", function()
  local kitty
  local previous_send
  local previous_pid
  local previous_tmux
  local previous_truecolor
  local previous_supports
  local observer
  local buf
  local capabilities = require("render_latex.graphics_capabilities")

  local function load_backend(pid)
    vim.fn.getpid = function()
      return pid
    end
    local previous_provider = vim.api.nvim_set_decoration_provider
    -- Allocation tests must not replace the live backend's decoration provider.
    vim.api.nvim_set_decoration_provider = function() end
    local ok, result = pcall(dofile, "lua/render_latex/image_backends/kitty.lua")
    vim.api.nvim_set_decoration_provider = previous_provider
    assert.is_true(ok, result)
    kitty = result
  end

  before_each(function()
    previous_send = vim.api.nvim_ui_send
    previous_pid = vim.fn.getpid
    previous_tmux = vim.env.TMUX
    previous_truecolor = vim.o.termguicolors
    previous_supports = capabilities.supports
    vim.env.TMUX = nil
    vim.o.termguicolors = true
    capabilities.supports = function()
      return true
    end
    vim.api.nvim_ui_send = function(sequence)
      if observer then
        for packet in sequence:gmatch("\027_G([^\027]*)\027\\") do
          local fields = {}
          for key, value in packet:match("^[^;]*"):gmatch("(%a)=([^,]+)") do
            fields[key] = value
          end
          observer(fields)
        end
      end
    end
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "$$", "x", "$$" })
    load_backend(1)
  end)

  after_each(function()
    observer = nil
    kitty.del(math.huge)
    vim.api.nvim_buf_delete(buf, { force = true })
    vim.api.nvim_ui_send = previous_send
    vim.fn.getpid = previous_pid
    vim.env.TMUX = previous_tmux
    vim.o.termguicolors = previous_truecolor
    capabilities.supports = previous_supports
  end)

  it("keeps live image and placement IDs unique beyond the old bit boundary", function()
    local seen = {}
    observer = function(fields)
      local id = fields.a == "t" and fields.i or fields.a == "p" and fields.p
      if id then
        assert.is_nil(seen[id], "reused live ID " .. id)
        seen[id] = true
      end
    end
    local ids = {}
    for row = 1, 9000 do
      ids[row] = kitty.set("png", { row = row, col = 1 })
    end
    for row, id in ipairs(ids) do
      assert.are.equal(row, kitty.get(id).row)
      assert.is_true(kitty.del(id))
      assert.is_nil(kitty.get(id))
    end
    assert.is_false(kitty.del(math.huge))
  end)

  it("wraps within 24 bits while preserving live images and anchors", function()
    load_backend(992)
    local live_images = {}
    local wrapped = false
    observer = function(fields)
      if fields.a == "t" then
        local id = tonumber(fields.i)
        assert.is_true(id > 0 and id <= 0xFFFFFF)
        assert.is_nil(live_images[id], "reused live image " .. id)
        live_images[id] = true
        wrapped = wrapped or id < 16384
      elseif fields.a == "d" then
        local id = tonumber(fields.i)
        assert.is_truthy(live_images[id], "deleted an unowned image")
        live_images[id] = nil
      end
    end
    local anchor = kitty.set("png", {
      row = 1,
      col = 1,
      width = 2,
      height = 2,
      anchor_buf = buf,
      anchor_win = vim.api.nvim_get_current_win(),
      anchor_row = 0,
      anchor_offset = 0,
    })
    local ids = {}
    for row = 1, 9000 do
      ids[row] = kitty.set("png", { row = row, col = 1 })
    end
    assert.is_true(wrapped)
    for row, id in ipairs(ids) do
      assert.are.equal(row, kitty.get(id).row)
      assert.is_true(kitty.del(id))
    end
    assert.is_truthy(kitty.get(anchor))
    assert.are.equal(2, vim.tbl_count(live_images))
    kitty.del(anchor)
    assert.are.equal(0, vim.tbl_count(live_images))
    local ns = vim.api.nvim_create_namespace("render-latex-kitty-anchors")
    assert.are.equal(0, #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}))
  end)

  it("keeps a live image intact through repeated allocation and cleanup", function()
    local live_images = {}
    observer = function(fields)
      if fields.a == "t" then
        assert.is_nil(live_images[fields.i], "overwrote a live image")
        live_images[fields.i] = true
      elseif fields.a == "d" then
        assert.is_truthy(live_images[fields.i])
        live_images[fields.i] = nil
      end
    end
    local retained = kitty.set("png", { row = 123, col = 1 })
    for _ = 1, 10000 do
      local id = kitty.set("png", { row = 2, col = 1 })
      assert.is_true(kitty.del(id))
    end
    assert.are.equal(123, kitty.get(retained).row)
    assert.are.equal(1, vim.tbl_count(live_images))
    kitty.del(retained)
    assert.are.equal(0, vim.tbl_count(live_images))
  end)

  it("cleans up image IDs after failed anchor creation", function()
    local live_images = {}
    observer = function(fields)
      if fields.a == "t" then
        live_images[fields.i] = true
      elseif fields.a == "d" then
        assert.is_truthy(live_images[fields.i])
        live_images[fields.i] = nil
      end
    end
    local ok = pcall(kitty.set, "png", {
      row = 1,
      col = 1,
      width = 2,
      height = 2,
      anchor_buf = buf,
      anchor_win = vim.api.nvim_get_current_win(),
      anchor_row = -1,
      anchor_offset = 0,
    })
    assert.is_false(ok)
    assert.are.equal(0, vim.tbl_count(live_images))
    assert.is_false(kitty.del(math.huge))
    local id = kitty.set("png", { row = 2 })
    assert.are.equal(2, kitty.get(id).row)
    kitty.del(id)
    assert.are.equal(0, vim.tbl_count(live_images))
  end)
end)
