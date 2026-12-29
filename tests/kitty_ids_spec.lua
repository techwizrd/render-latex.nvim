---@module 'luassert'

describe("render_latex.kitty_ids", function()
  local kitty
  local previous_send
  local previous_pid
  local previous_tmux
  local observer

  local function load_backend(pid)
    vim.fn.getpid = function()
      return pid
    end
    kitty = dofile("lua/render_latex/image_backends/kitty.lua")
  end

  before_each(function()
    previous_send = vim.api.nvim_ui_send
    previous_pid = vim.fn.getpid
    previous_tmux = vim.env.TMUX
    vim.env.TMUX = nil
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
    load_backend(1)
  end)

  after_each(function()
    observer = nil
    kitty.del(math.huge)
    vim.api.nvim_ui_send = previous_send
    vim.fn.getpid = previous_pid
    vim.env.TMUX = previous_tmux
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

  it("wraps within 24 bits while preserving live images", function()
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
    local anchor = kitty.set("png", { row = 1, col = 1 })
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
    assert.are.equal(1, vim.tbl_count(live_images))
    kitty.del(anchor)
    assert.are.equal(0, vim.tbl_count(live_images))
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
end)
