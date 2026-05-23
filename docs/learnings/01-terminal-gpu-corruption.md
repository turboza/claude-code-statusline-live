# 01 — Cursor/VSCode terminal GPU glyph corruption (May 2026)

## Symptom

Text in the Cursor integrated terminal rendered as garbled glyphs intermittently — characters replaced with wrong shapes that looked like a font fallback. The text became readable when **highlighted with the mouse**.

## Why "highlight makes it readable" is the smoking gun

The underlying text data is correct. Selecting text forces xterm.js to repaint the selection region, which rebinds the GPU texture atlas and shows the correct glyphs temporarily. If a different bug were corrupting the actual bytes (e.g. DEC Special Graphics), highlighting wouldn't fix anything because the wrong characters would be in the buffer.

## Root cause

xterm.js GPU texture atlas corruption, triggered by Claude Code's TUI doing full-buffer redraws on every status update. On macOS Apple Silicon under `TERM_PROGRAM=vscode`, the redraws hammer the GPU renderer faster than it can flush the glyph atlas, and stale glyphs from the cache start appearing in wrong positions.

Confirmed in upstream issues: anthropics/claude-code#59915, #59163, #10794.

## Fix

```json
// Cursor / VSCode user settings.json
"terminal.integrated.gpuAcceleration": "off"
```

Falls back to canvas/DOM renderer, which doesn't use the GPU glyph cache. Tradeoff: slightly higher CPU during heavy output, marginally less smooth scrolling. Imperceptible on M-series Mac for normal dev work.

## Quick recovery (no restart)

`Cmd+=` then `Cmd+-` forces xterm.js to redraw its texture atlas. Selection-drag over corrupted text also triggers a partial repaint.

## Diagnostic rule of thumb

| Symptom | Layer | Fix |
|---|---|---|
| Highlight reveals correct text | Renderer (GPU) | `gpuAcceleration: off` |
| Uppercase letters eaten from prompt above | ANSI escape leakage in script | See learning 02 |
| Branch-name `o` → `↻` arrows, persists after highlight | DEC Special Graphics (`\033(0`) leaked | Plain-ASCII chars, avoid `█░` near color codes |

These three problems look similar but have different fixes. Identify by behavior under selection.
