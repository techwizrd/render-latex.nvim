---@module 'luassert'

describe("render_latex.kitty_placements", function()
  local kitty
  local sent
  local previous_send
  local previous_tmux

  before_each(function()
    previous_send = vim.api.nvim_ui_send
    previous_tmux = vim.env.TMUX
    vim.env.TMUX = nil
    sent = {}
    vim.api.nvim_ui_send = function(sequence)
      sent[#sent + 1] = sequence
    end
    kitty = require("render_latex.image_backends.kitty")
  end)

  after_each(function()
    kitty.del(math.huge)
    vim.api.nvim_ui_send = previous_send
    vim.env.TMUX = previous_tmux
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
