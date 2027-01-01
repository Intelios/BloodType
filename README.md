<div align="center">
  <img src="native/icon.svg" width="84" height="84" alt="BloodType icon" />
  <h1>BloodType</h1>
  <p><strong>Switch projects in one click, edit Markdown and text, and keep terminals running in the background.</strong></p>
  <p>
    <sub>macOS 15+ &nbsp;·&nbsp; ~5 MB app &nbsp;·&nbsp; ~99 MB RAM across 7 projects &amp; 14 terminals &nbsp;·&nbsp; 0% idle CPU &nbsp;·&nbsp; Written in <a href="https://github.com/anomalyco/blood">Blood</a></sub>
  </p>
</div>

<br />

BloodType is a small macOS workspace built for doing three things well: jumping between project folders, editing notes and plain text, and keeping shells alive while you work somewhere else. It follows macOS Light and Dark mode (using Zed's *One Light* and *macOS Classic Dark* palettes) and sleeps completely when nothing is happening.

## The Window

Everything lives in one window, arranged left to right:

| Project strip | File tree | Editor | Terminals |
| :--- | :--- | :--- | :--- |
| Coloured tiles down the left edge. Hover to reveal names, drag to reorder, click to swap. | Live folder tree with Material file icons and dimmed gitignored files. | Plain text and Markdown with soft wrap, find, and optional Live Preview. | Multiple `zsh` tabs per project that keep running while you work in other projects. |

## What It Does

- **Projects stay warm.** Each project keeps its own open files, scroll positions, expanded folders, and running terminals. Switch with a click on the left rail or <kbd>⌘1</kbd>–<kbd>⌘9</kbd>.
- **Markdown without clutter.** Syntax colouring (including inside ```` ``` ```` code fences), nested list guides, <kbd>⇧↩</kbd> to continue or clear list items, and two-space list indenting on <kbd>⇥</kbd> / <kbd>⇧⇥</kbd>. Press <kbd>⇧⌘M</kbd> for **Live Preview** — scaled headings, bullets, blockquotes, rules, code blocks, and clickable checkboxes, revealing raw syntax on whichever line your caret is on.
- **Background shells.** Every project gets its own `zsh` tabs. Leaving a project never pauses or drops its shells, and closing a tab, project, or the app only asks first when a command is still running inside one.
- **Session & file safety.** Open projects, tabs, caret positions, and unsaved edits are saved automatically and restored on next launch. Files changed on disk reload on their own, or ask whether to reload or keep yours when you have unsaved edits.

> **Left out on purpose:** language servers, git operations (beyond dimming gitignored files), split panes, a file finder, plugins, a settings screen, and an auto-updater.

## Shortcuts

| | Workspace | | Editor |
| :--- | :--- | :--- | :--- |
| <kbd>⌘O</kbd> | Add project folder | <kbd>⌘N</kbd> / <kbd>⌘S</kbd> | New file / Save file |
| <kbd>⌘1</kbd>–<kbd>⌘9</kbd> | Switch to project 1–9 | <kbd>⇧⌘M</kbd> | Toggle Markdown Live Preview |
| <kbd>⌘T</kbd> | New terminal tab | <kbd>⌘F</kbd> | Find in file (<kbd>⌘G</kbd> / <kbd>⇧⌘G</kbd> next/prev) |
| <kbd>⌘W</kbd> | Close active file or terminal | <kbd>⇧↩</kbd> | Next Markdown list item |
| <kbd>⌘B</kbd> / <kbd>⌘J</kbd> | Toggle file tree / terminal pane | <kbd>⇥</kbd> / <kbd>⇧⇥</kbd> | Indent / outdent list or selection |
| <kbd>⌥⌘R</kbd> | Reveal selected item in Finder | <kbd>⌘Click</kbd> | Open link under cursor |

You can also pass folder paths on launch (`BloodType /path/to/project`) to add or focus them.

## Build & Install

Requires **macOS 15+**, Xcode Command Line Tools, and the [Blood](https://github.com/anomalyco/blood/tree/v0.0.25) toolchain pinned to **`0.0.25`** (at `~/.blood/bin/blood`, or set `BLOOD=/path/to/blood`).

```sh
scripts/bundle.sh              # builds BloodType.app and installs to /Applications
scripts/bundle.sh --no-install # builds build/BloodType.app only
```

There is no settings window: font sizes, default pane widths, terminal scrollback, and both colour themes sit at the top of [`settings.blood`](settings.blood). Edit them and re-run `scripts/bundle.sh`.

## For Developers

```sh
blood check --all-errors                               # typecheck
blood test                                             # run all tests (-k NAME to filter)
blood lint *.blood                                     # lint
blood build --dev bloodtype.main -o build/bloodtype-dev
```

BloodType writes its session to `~/Library/Application Support/BloodType/session.json`. When testing a build, point `BLOODTYPE_STATE` at a temp directory and start from the repository root (so `native/icons.pack` resolves) to keep your real session untouched:

```sh
BLOODTYPE_STATE=$(mktemp -d) ./build/bloodtype-dev
```

### Codebase Map

| Files | What lives there |
| :--- | :--- |
| `main.blood` | Window setup, event loop, shortcuts, mouse routing |
| `state.blood` | Application model, messages, pane layout (`areas`). No I/O |
| `settings.blood` | Fonts, type scale, sizes, scrollback limit, light & dark palettes |
| `rail.blood`, `chrome.blood` | Project strip, file tree, tabs, draggable dividers |
| `editor.blood`, `edit_input.blood`, `editor_view.blood` | Caret & editing, keyboard/mouse input, find bar, drawing |
| `textbuf.blood`, `wrap.blood`, `mdstyle.blood`, `format.blood` | Text buffer & word undo, soft wrap, Markdown colouring, Live Preview. No I/O |
| `term.blood`, `pty_worker.blood` | Terminal tabs; a single background thread multiplexes every shell |
| `docs.blood`, `tree.blood`, `gitignore.blood`, `session.blood` | Disk I/O, folder tree, gitignore dimming, session save & restore |
| `icons.blood`, `native.blood`, `native/mac_shim.m` | Material file icons (`scripts/icons.py`), AppKit dark-mode & `FSEvents` shim |

### Keeping It Light

If you fork or borrow from this repo, three choices do most of the memory and battery work:

1. **No idle timers or polling.** Even the terminal cursor is solid by default (`CURSOR_BLINK = false`). The main thread blocks in `poll` until input, PTY output, or an `FSEvents` callback wakes it.
2. **Only the active view does work.** Inactive projects and hidden terminals are never laid out or drawn, only visible rows of the open file and tree are emitted, and hidden terminals compress idle scrollback in the background.
3. **Two Metal drawables instead of three.** `CAMetalLayer.maximumDrawableCount` is capped at `2` in [`native/mac_shim.m`](native/mac_shim.m), saving ~28 MB on a full Retina screen.

### Third-Party Code

`pty_worker.blood` is adapted from `apps/bterm` in Blood (MIT), and file icons come from the Material Icon Theme for Zed (Apache 2.0 / MIT). Full notices are in [`THIRD-PARTY.md`](THIRD-PARTY.md).
