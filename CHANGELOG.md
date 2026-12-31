# Changelog

All notable changes to `render-latex.nvim` will be documented in this file.

This project follows a practical changelog format inspired by [Keep a Changelog](https://keepachangelog.com/). Version numbers will use semantic versioning once the first release is tagged.

## Unreleased

## 0.1.0-rc6 - 2026-12-31

### Fixed

- Moved the rolling `unreleased` tag after publishing worker assets so source archives match the published build.
- Restricted Kitty cleanup to this plugin's image IDs and freed deleted image data.
- Skipped graphics queries on Neovim older than 0.12 to prevent terminal replies from being inserted into buffers; known compatible terminals retain ordinary rendering.
- Accepted Kitty graphics replies without the terminator stripped by Neovim, restoring graphics detection and optional feature diagnostics.
- Prevented Kitty image and placement ID collisions during long sessions, including 24-bit wraparound, and released ID reservations during cleanup.
- Reused freed Kitty anchor highlight groups so repeated rendering and failed placements do not grow the highlight-name registry.
- Restored active Kitty anchor colors after theme changes without retransmitting images or reviving freed highlight slots.
- Released Kitty placement state after failed anchor upgrades and terminal deletion errors, including bulk cleanup.
- Kept oversized equation images inside their window and source-provided bounds by revealing editable source until enough horizontal space is available.
- Reduced editing overhead in long notes by reusing Markdown scan context for same-height ordinary edits while retaining conservative rescans for structural changes.

### Changed

- Updated RaTeX to 0.1.16 at revision `505481a`, including corrected vector-arrow placement, operator spacing, radical-bar drawing, reduced parser cloning, and the earlier equation-tag fixes and dependency cleanup. Existing render caches regenerate when upgrading to this revision.

### Added

- Added cached Kitty feature diagnostics to status, doctor, and health, with unknown results preserving existing rendering.
- Added experimental `image.placement = "placeholder"` for concealed equations with confirmed Unicode placeholder and relative-placement support. The default remains absolute placement.
- Marked focused preview images as transient when the terminal confirms support.

## 0.1.0-rc5 - 2026-10-17

### Changed

- Added default-on live previews below focused display equations while editing, keeping raw LaTeX visible during edits.
- Upgraded RaTeX to 0.1.15 (pinned revision `7d9f9a3`), and versioned the worker render cache to prevent stale output after renderer upgrades.
- Made local, CI, and release worker builds use the committed Cargo lockfile.
- Declared Rust 1.96 as the minimum toolchain for source builds; prebuilt worker installs do not require Rust.

### Fixed

- Added a `LocalAppData` cache-directory fallback for native Windows worker startup when `HOME` is unavailable. Thanks to [tomried](https://github.com/tomried) for contributing the fix in [#11](https://github.com/techwizrd/render-latex.nvim/pull/11).
- Kept equation positions correct after multi-line pastes, deletions, and replacements.
- Reduced typing delays in notes with densely packed adjacent equations.
- Revealed raw equations when images cannot fit in visible windows and restored rendering after resizing.
- Ignored queued output from replaced worker processes to prevent request timeouts after restarts.
- Rejected excessive equation layouts before expanding drawing commands, preventing worker allocation failures.
- Rebuilt damaged cache metadata and PNG files using checksums, avoiding full pixel decoding on disk-cache hits. Existing cache entries regenerate once after the format update.
- Updated distant equations after Markdown fence, frontmatter, comment, and display-delimiter edits.
- Reduced editing stalls by caching scan context and avoiding unnecessary full-document Tree-sitter parsing.
- Normalized fallback equation text without surrounding display delimiters, including single-line blockquotes.
- Preserved user setup options when the plugin entrypoint loads after explicit setup.
- Cleared stale Kitty image placements across tab, buffer, and window transitions.
- Kept equation rendering active around plugin utility floats without leaving stale suppression state.
- Preserved raw LaTeX when rendered images cannot be read, placed, or updated.
- Accepted Kitty protocol responses from both Neovim 0.10 and newer Neovim event shapes.
- Bounded retained worker stderr and handled synchronous worker pipe write failures without leaving requests pending.

## 0.1.0-rc4 - 2026-05-31

### Changed

- Added prebuilt worker support for Linux ARM64 / Asahi Linux.
- Added Windows ARM64 worker builds to CI plus release and unreleased prebuilt assets.
- Added temporary `latest` installer fallbacks from tagged releases to the rolling `unreleased` prerelease for Linux ARM64 and Windows ARM64 until the next tagged release publishes those worker assets.
- Switched non-tmux Kitty graphics detection from terminal-specific environment checks to a protocol probe with cached results.
- Made `:RenderLatex build` run asynchronously and refresh visible buffers through the same worker-ready path used by installs.
- Switched long-running worker build and install commands to native Neovim progress messages.
- Added a rolling `unreleased` GitHub prerelease workflow for non-tag `main` pushes.
- Requeued all visible buffers on `ColorScheme` so theme switches rerender visible equations automatically.
- Optimized scrolling by adding a lightweight `WinScrolled` refresh path, coalescing repeated scroll events, and batching Kitty placement updates.
- Added fold-aware visibility so equations inside closed folds stay hidden until the fold is opened again.
- Added virtual padding for inline math conceals in Markdown pipe tables so table borders keep their expected width more often.
- Improved first-run worker install scheduling so plugin-manager options can override defaults before automatic installs start.
- Improved worker error reporting and shutdown handling.
- Preferred Kitty graphics over the Neovim image API in tmux auto-detection when passthrough is available, while still falling back to `vim.ui.img` when Kitty is unavailable.
- Made Kitty backend probing more tolerant of slow terminal responses by increasing the timeout and retrying unsupported probe results.
- Allowed focused display equations to render in Normal mode on first view while preserving raw reveal behavior while editing.
- Scoped `render-markdown.nvim` compatibility diagnostics to the current buffer and reported global, buffer-local, and LaTeX rendering state separately.

### Fixed

- Fixed the worker exit callback to capture the spawned process handle correctly so LuaLS typecheck passes and worker recovery can reset state after process exit.
- Fixed Ghostty and other Kitty graphics-compatible terminals being reported as unsupported outside tmux.
- Avoided noisy worker-unavailable warnings while a worker build is in progress.
- Fixed repro configs to resolve the plugin root relative to `repro/common.lua` instead of using a machine-specific absolute path.
- Fixed stale cached equations after line deletions, including deleting display math at end of file.
- Fixed render scheduling while floating UI is visible so work can still reach the worker while image placement stays suppressed.
- Fixed configured `worker.bin` status and health reporting when the configured path is not executable.
- Avoided repeated full-buffer inline fallback scans for buffers with no display equations.
- Fixed rendering startup when the `markdown_inline` Treesitter query/parser is unavailable by falling back to non-Treesitter display math detection.
- Fixed tmux backend diagnostics so passthrough-disabled sessions are reported clearly and explicit Kitty configuration can force passthrough when terminal markers are unavailable inside tmux.
- Fixed stuck worker requests by timing out hung requests, terminating stale worker handles safely, and scheduling bounded render retries after worker reset errors.
- Fixed tmux health and doctor diagnostics so they no longer claim Kitty passthrough is in use when the Neovim image backend is selected.
- Clarified doctor diagnostics by using `status` and `suggested action` labels instead of overloading `recommendation`.
- Fixed experimental jupynvim diagnostics and source API guards so unavailable or disabled notebook sources do not report invalid ranges, loaded notebook status stays consistent, and invalid custom `display_equations()` returns are ignored safely.
- Fixed experimental jupynvim editing behavior so moving the cursor into a rendered notebook equation reveals the source in Normal mode.
- Fixed right-aligned equation labels on Neovim 0.10 by falling back to end-of-line virtual text when `eol_right_align` extmarks are unavailable.
- Fixed Kitty image rendering on Neovim 0.10 by falling back to raw terminal output through stderr when `nvim_ui_send()` is unavailable.
- Fixed focused rendered equations in normal Markdown and custom sources so entering an already-rendered equation reveals the raw LaTeX source.
- Fixed stale equation images after dirty focused equations are cleared or detached, and reduced inline fallback scanning to the visible range prefix.

## 0.1.0-rc2 - 2026-05-16

### Changed

- Split Rust checks out of the Neovim CI matrix so stable Neovim coverage only runs plugin tests.

### Fixed

- Fixed image backend tests on stable Neovim versions where `vim.ui.img` is unavailable.
- Avoided noisy first-run render warnings while the prebuilt worker is still installing in the background.

## 0.1.0-rc1 - 2026-05-16

### Added

- Added zero-config setup with background prebuilt worker installation.
- Added `:RenderLatex install` for manually downloading the platform worker.
- Added managed worker discovery under Neovim's data directory.
- Added GitHub CI and release workflows for Lua checks, worker builds, release assets, and checksums.
- Added `CONTRIBUTING.md` with development commands, repros, release notes, and compatibility policy.
- Added README badges and demo image.
- Added Apache-2.0 license file.
- Added installer and setup regression tests.

### Changed

- Reworked `README.md` to focus on fast user onboarding and clear troubleshooting.
- Made `setup()` idempotent so plugin-manager defaults and user overrides compose safely.
- Improved worker diagnostics in `:RenderLatex doctor` and `:checkhealth render_latex`.
- Improved render-path behavior so unsupported transient modes no longer clear cached state.
- Reduced repeated full-buffer work for visible-range inline math detection.
- Made worker shutdown quieter for intentional exits.
- Committed `Cargo.lock` for reproducible worker release builds.

### Fixed

- Preserved focused-equation dirty tracking while transient UI suppression is active.
- Avoided repeated inline fallback scans across multiple visible windows.
- Reported Linux ARM64 as unsupported for prebuilt worker downloads until a release asset exists.

## 0.1.0 - Upcoming

Initial public release target.

Expected highlights:

- Markdown display math rendering for `$$ ... $$` and `\[ ... \]` blocks.
- Lightweight inline math fallback for `$...$` and `\(...\)` spans.
- Persistent Rust worker backed by RaTeX.
- Neovim image API and Kitty graphics backend support, including tmux passthrough.
- Compatibility diagnostics for `obsidian.nvim` and `render-markdown.nvim`.
- Prebuilt workers published with releases for Linux x64, macOS x64, macOS arm64, and Windows x64.
