---@module 'luassert'

describe("render_latex.graphics_capabilities", function()
  local capabilities = require("render_latex.graphics_capabilities")
  local previous_tmux
  local previous_timer
  local timeout
  local closed
  local sent
  local compat = require("render_latex.compat")
  local previous_query_support

  before_each(function()
    capabilities.reset_for_tests()
    previous_query_support = compat.supports_graphics_queries
    compat.supports_graphics_queries = function()
      return true
    end
    previous_tmux = vim.env.TMUX
    previous_timer = vim.uv.new_timer
    vim.env.TMUX = nil
    sent, closed = {}, false
    vim.uv.new_timer = function()
      return {
        start = function(_, _, _, callback)
          timeout = callback
        end,
        stop = function() end,
        is_closing = function()
          return closed
        end,
        close = function()
          closed = true
        end,
      }
    end
  end)

  after_each(function()
    capabilities.reset_for_tests()
    vim.env.TMUX = previous_tmux
    vim.uv.new_timer = previous_timer
    compat.supports_graphics_queries = previous_query_support
  end)

  local function start()
    capabilities.start(function(sequence)
      sent[#sent + 1] = sequence
    end)
    local ids = {}
    for control in sent[1]:gmatch("\027_G(.-)\027\\") do
      ids[control:match("e=(%a)")] = control:match("i=(%d+)")
    end
    return ids
  end

  it("caches confirmed features with unordered fields and string responses", function()
    local ids = start()
    vim.api.nvim_exec_autocmds("TermResponse", {
      data = "\027_GU=1,e=T,i="
        .. ids.T
        .. ";OK\027\\"
        .. "\027_GQ=1,i="
        .. ids.p
        .. ",P=1,e=p;OK\027\\"
        .. "\027_GN=1,e=t,i="
        .. ids.t
        .. ";OK\027\\",
    })
    assert.are.equal("supported", capabilities.status().placeholders)
    assert.are.equal("supported", capabilities.status().relative)
    assert.are.equal("supported", capabilities.status().transient)
    assert.is_false(capabilities.status().probing)
    assert.is_true(closed)
    capabilities.start(function()
      error("must not probe twice")
    end)
  end)

  it("does not mistake legacy OK responses for feature support", function()
    local ids = start()
    vim.api.nvim_exec_autocmds(
      "TermResponse",
      { data = { sequence = "\027_Gi=" .. ids.T .. ";OK\027\\" } }
    )
    assert.are.equal("unknown", capabilities.status().placeholders)
    vim.api.nvim_exec_autocmds(
      "TermResponse",
      { data = { sequence = "\027_Gi=" .. ids.p .. ",e=p,P=1;OK\027\\" } }
    )
    assert.are.equal("unsupported", capabilities.status().relative)
    vim.api.nvim_exec_autocmds(
      "TermResponse",
      { data = { sequence = "\027_Gi=" .. ids.t .. ",e=t,N=1;EINVAL: unavailable\027\\" } }
    )
    assert.are.equal("unsupported", capabilities.status().transient)
  end)

  for _, shape in ipairs({ "string", "table" }) do
    it("accepts stripped terminal replies in " .. shape .. " event data", function()
      local ids = start()
      for _, response in ipairs({
        "\027_GU=1,e=T,i=" .. ids.T .. ";OK",
        "\027_GQ=1,i=" .. ids.p .. ",P=1,e=p;OK",
        "\027_GN=1,e=t,i=" .. ids.t .. ";OK",
      }) do
        local data = shape == "table" and { sequence = response } or response
        vim.api.nvim_exec_autocmds("TermResponse", { data = data })
      end
      assert.are.same({
        placeholders = "supported",
        relative = "supported",
        transient = "supported",
        probing = false,
      }, capabilities.status())
      assert.is_true(closed)
    end)
  end

  it("rejects stripped errors and ignores unrelated responses", function()
    local ids = start()
    for _, response in ipairs({ "\027[?62;c", "\027_Gi=999,e=T,U=1;OK" }) do
      vim.api.nvim_exec_autocmds("TermResponse", { data = { sequence = response } })
    end
    assert.are.equal("unknown", capabilities.status().placeholders)
    assert.is_true(capabilities.status().probing)
    vim.api.nvim_exec_autocmds(
      "TermResponse",
      { data = { sequence = "\027_Gi=" .. ids.T .. ",e=T,U=1;EINVAL: unsupported" } }
    )
    assert.are.equal("unsupported", capabilities.status().placeholders)
  end)

  it("does not let malformed packets swallow a valid stripped reply", function()
    local ids = start()
    vim.api.nvim_exec_autocmds(
      "TermResponse",
      { data = { sequence = "\027_Gi=999;unfinished\027_GU=1,e=T,i=" .. ids.T .. ";OK" } }
    )
    assert.are.equal("supported", capabilities.status().placeholders)
    assert.are.equal("unknown", capabilities.status().relative)
    assert.is_true(capabilities.status().probing)
  end)

  it("leaves unknown on timeout and cleans up without retrying", function()
    start()
    vim.api.nvim_exec_autocmds(
      "TermResponse",
      { data = { sequence = "\027_Gi=999,e=T,U=1;OK\027\\" } }
    )
    assert.are.equal("unknown", capabilities.status().placeholders)
    timeout()
    assert.is_true(vim.wait(100, function()
      return not capabilities.status().probing
    end))
    assert.is_true(closed)
    capabilities.start(function()
      error("must not retry")
    end)
  end)

  it("does not send feature probes through tmux", function()
    vim.env.TMUX = "test"
    capabilities.start(function()
      error("must not send")
    end)
    assert.are.equal("unknown", capabilities.status().relative)
    assert.is_false(capabilities.status().probing)
  end)

  it("leaves optional capabilities unknown when APC replies are unsafe", function()
    compat.supports_graphics_queries = function()
      return false
    end
    capabilities.start(function()
      error("must not send an unsafe query")
    end)
    assert.are.same(
      { placeholders = "unknown", relative = "unknown", transient = "unknown", probing = false },
      capabilities.status()
    )
  end)

  it("cleans up after send failures", function()
    capabilities.start(function()
      error("send failed")
    end)
    assert.is_false(capabilities.status().probing)
    assert.is_true(closed)
  end)

  it("ignores queued timeouts belonging to a previous probe", function()
    start()
    local old_timeout = timeout
    capabilities.reset_for_tests()
    capabilities.start(function() end)
    old_timeout()
    local drained = false
    vim.schedule(function()
      drained = true
    end)
    assert.is_true(vim.wait(100, function()
      return drained
    end))
    assert.is_true(capabilities.status().probing)
  end)
end)
