# Design

## Layout

Two lines. Top line is high-frequency information you glance at constantly; bottom line is contextual stuff (where you are, what efficiency you're at).

```
claude-sonnet-4-6 | ctx ████░░░░░░ 42% | $4.66 (+$0.2554) | 5h:15% 7d:8%
acme/widget main* | $0.018/ln
```

| Field | Source | Why |
|---|---|---|
| Model name | `model.display_name` | Always know what you're paying for |
| Context bar | `context_window.used_percentage` | Visual fuel gauge, colored green/yellow/red |
| `$4.66` | `cost.total_cost_usd` | Running session total |
| `(+$0.2554)` | computed delta vs prompt baseline | Live per-prompt cost, ticks up while Claude works |
| Rate limits | `rate_limits.five_hour`, `rate_limits.seven_day` | Don't surprise yourself with hitting the limit |
| Repo / branch | `git` from `cwd` | Like a p10k prompt — know your context |
| `*` | git dirty check | Uncommitted state |
| `$0.018/ln` | `total_cost / (added + removed)` | Efficiency dial — high means lots of cost, few lines |

## The per-prompt cost meter

This is the unique feature. Existing statuslines show session totals; this one isolates **the current prompt**.

### State

One temp file per session: `/tmp/claude-statusline-${session_id}-promptbaseline`. Holds a single number: `cost.total_cost_usd` at the moment the most recent prompt started.

### Lifecycle

```
User types prompt → ENTER
        │
        ▼
UserPromptSubmit hook fires
        │
        └── deletes baseline file
        ▼
Claude begins work, statusline renders
        │
        ├── baseline file missing → write current cost into it, no (+$) shown yet
        ▼
Refresh tick (every 3s)
        │
        ├── baseline file exists → delta = current - baseline → show (+$0.0400)
        ▼
Claude finishes, more refreshes
        │
        ├── delta stops growing, value stays visible until next prompt
        ▼
User types next prompt → ENTER
        │
        └── hook deletes baseline → cycle restarts
```

### Why not detect prompt boundary inside the statusline?

The statusline JSON doesn't expose "is this a new prompt?". You could read `transcript_path` and count user messages, but that's a file read on every render. A hook is cleaner — it fires exactly once per prompt, by definition.

### Why a temp file instead of an env var?

Hooks and the statusline run in separate subshells. Env vars don't survive. A file on disk is the cheapest IPC.

## ANSI strategy

Single-pass `\033` interpretation. All color values are stored as 4-byte literal strings (`'\033[35m'` — backslash-zero-three-three-bracket-3-5-m). Variables are concatenated into a result string. One final `printf '%b\033[0m\n' "$result"` interprets escapes exactly once and emits a hard reset at end.

Never put a color variable inside `printf`'s format string. The format string itself gets escape-interpreted by `printf`, and if a variable in it contains literal `\033`, you get the same byte interpreted twice in different contexts. That mismatch leaks unterminated CSI sequences into the terminal, which eats uppercase letters from the prompt above. See [learnings/02](learnings/02-ansi-escape-leakage.md).

## Color thresholds

| Metric | Green | Yellow | Red |
|---|---|---|---|
| Context % | < 60% | 60–84% | ≥ 85% |
| Rate limit % | < 60% | 60–84% | ≥ 85% |

Single 8-color palette. No truecolor (`\033[38;2;R;G;Bm`) — Claude Code's terminal parser doesn't handle it reliably.

## Dependencies

`bash`, `jq`, `awk`, `git`. All present on macOS by default (`jq` via Homebrew). No `bc`, no Node, no Python. The point is fast startup — this script runs every 3 seconds. Adding Node would add ~100ms per render.

## What's NOT here (and why)

- **Token speed widgets** — `ccstatusline` does this well; would require state tracking across calls
- **Powerline/Nerd Font glyphs** — increases install friction; plain ASCII is universal
- **Multiple themes** — pick one good default rather than a configuration matrix
- **Truecolor RGB** — Claude Code parser limitation, see above
- **Block timer / 5h-block progress** — not a daily-driver concern for most users
- **Custom widget framework** — this is a 100-line script, not a platform

If you want any of those, [ccstatusline](https://github.com/sirmalloc/ccstatusline) has them.

## Credits

Prior art consulted while building this:

- **[vfmatzkin/claude-statusline](https://github.com/vfmatzkin/claude-statusline)** — 8-color ANSI bash statusline. Source of the conservative palette choice and the single-pass escape strategy after debugging an earlier fork.
- **[sirmalloc/ccstatusline](https://github.com/sirmalloc/ccstatusline)** — the actively maintained TUI-driven statusline. The optional component menu in this project (burn rate, lines delta, words written, session level, rate limit countdown, etc.) is modeled on widgets ccstatusline ships. The `--no-optional-locks` git fix was adopted from ccstatusline v2.2.14.

The JSON schema documented in [`learnings/03-statusline-json-schema.md`](learnings/03-statusline-json-schema.md) was assembled from upstream Claude Code GitHub issues and the [AKCodez statusline gist](https://gist.github.com/AKCodez/ffb420ba6a7662b5c3dda2edce7783de).
