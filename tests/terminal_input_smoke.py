"""Check graphics probes against a real Neovim TUI and a simulated terminal."""

import json
import os
from pathlib import Path
import re
import select
import subprocess
import sys
import tempfile
import time


def smoke(binary, known_terminal):
    import fcntl
    import pty
    import struct
    import termios

    root = Path(__file__).resolve().parent.parent
    with tempfile.TemporaryDirectory(prefix="render-latex-terminal-input-") as directory:
        temporary = Path(directory)
        result_path = temporary / "result.json"
        fixture = temporary / "init.lua"
        fixture.write_text(
            r"""
vim.opt.runtimepath:prepend(vim.env.RENDER_LATEX_TEST_ROOT)
require('render_latex.config').setup({ install = { auto = false }, image = { backend = 'kitty' } })
vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'source must stay editable' })
local backend = require('render_latex.image_backend')
_G.render_latex_finish = function()
  if vim.fn.has('nvim-0.12') == 1 then
    assert(vim.wait(2000, function()
      local status = backend.status()
      return not status.kitty_probing and not status.capabilities.probing
    end, 10), 'graphics probes did not complete')
  end
  vim.fn.writefile({ vim.json.encode({
    lines = vim.api.nvim_buf_get_lines(0, 0, -1, false),
    query_support = vim.fn.has('nvim-0.12') == 1,
    available = backend.get() ~= nil,
    capabilities = require('render_latex.graphics_capabilities').status(),
  }) }, vim.env.RENDER_LATEX_TEST_RESULT)
  vim.cmd('qa!')
end
backend.probe_capabilities()
backend.get()
vim.api.nvim_chan_send(vim.v.stderr, '\027]777;render-latex-input-ready\007')
"""
        )
        env = os.environ.copy()
        for key in (
            "KITTY_WINDOW_ID", "WEZTERM_EXECUTABLE", "GHOSTTY_RESOURCES_DIR",
            "TERM_PROGRAM", "TMUX", "TMUX_NEST_COUNT",
        ):
            env.pop(key, None)
        env.update(
            TERM="xterm-256color",
            TERM_PROGRAM="ghostty" if known_terminal else "unknown",
            RENDER_LATEX_TEST_ROOT=str(root),
            RENDER_LATEX_TEST_RESULT=str(result_path),
            NVIM_LOG_FILE=str(temporary / "nvim.log"),
            XDG_DATA_HOME=str(temporary / "data"),
            XDG_CACHE_HOME=str(temporary / "cache"),
            XDG_STATE_HOME=str(temporary / "state"),
        )
        master, slave = pty.openpty()
        process = None
        queries = []
        pending = b""
        ready = False
        try:
            fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 80, 0, 0))
            process = subprocess.Popen(
                [binary, "-u", "NONE", "-i", "NONE", "-c", "luafile " + str(fixture)],
                stdin=slave, stdout=slave, stderr=slave, env=env,
            )
            os.close(slave)
            slave = None
            deadline = time.monotonic() + 10
            while time.monotonic() < deadline:
                if not select.select([master], [], [], 0.05)[0]:
                    if process.poll() is not None:
                        break
                    continue
                try:
                    chunk = os.read(master, 65536)
                except OSError:
                    break
                if not chunk:
                    break
                pending += chunk
                while True:
                    match = re.search(rb"\x1b_G([^\x1b]*)\x1b\\", pending)
                    if not match:
                        break
                    control = match.group(1).split(b";", 1)[0]
                    fields = dict(field.split(b"=", 1) for field in control.split(b",") if b"=" in field)
                    if fields.get(b"a") == b"q":
                        queries.append(fields)
                        response = b"\x1b_Gi=" + fields[b"i"]
                        if b"e" in fields:
                            for key in (b"e", b"U", b"P", b"Q", b"N"):
                                if key in fields:
                                    response += b"," + key + b"=" + fields[key]
                        os.write(master, response + b";OK\x1b\\")
                    pending = pending[match.end():]
                if not ready and b"render-latex-input-ready\x07" in pending:
                    ready = True
                    os.write(master, b"\x1b:lua _G.render_latex_finish()\r")
                if ready and result_path.exists() and process.poll() is not None:
                    break
            assert result_path.exists(), "TUI did not complete the test handshake"
            result = json.loads(result_path.read_text())
            assert result["lines"] == ["source must stay editable"], result
            assert bool(queries) == result["query_support"], (queries, result)
            if known_terminal or result["query_support"]:
                assert result["available"], result
            feature_status = "supported" if result["query_support"] else "unknown"
            assert result["capabilities"] == {
                "placeholders": feature_status,
                "relative": feature_status,
                "transient": feature_status,
                "probing": False,
            }, result
        finally:
            if process is not None:
                if process.poll() is None:
                    process.terminate()
                try:
                    process.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()
            os.close(master)
            if slave is not None:
                os.close(slave)
    print(f"Terminal input smoke passed: known_terminal={known_terminal}")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("usage: python tests/terminal_input_smoke.py NVIM")
    if os.name != "posix":
        raise SystemExit("terminal input smoke requires POSIX PTYs")
    for known in (False, True):
        smoke(sys.argv[1], known)
