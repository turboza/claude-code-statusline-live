# Design

## Layout

Two lines. Top line is high-frequency information you glance at constantly; bottom line is contextual stuff (where you are, what efficiency you're at).

```
Sonnet 4.6 | ctx ████░░░░░░ 42% | $4.66 (+$0.2554) | 5h:15% 7d:8%
acme/widget main* | $0.018/ln | cache 98%
```

| Field | Source | Why |
|---|---|---|
| Model name (shortened) | `model.display_name` via `short_model()` | Always know what you're paying for; long Anthropic IDs get mapped to readable short forms |
| Context bar | `context_window.used_percentage` | Visual fuel gauge, colored green/yellow/red |
| `$4.66` | `cost.total_cost_usd` (cyan) | Running session total |
| `(+$0.2554)` | computed delta vs `Stop`-hook-reset baseline | Live per-prompt cost; color-tiered green/yellow/red |
| Rate limits | `rate_limits.five_hour`, `rate_limits.seven_day` | Don't surprise yourself with hitting the limit |
| Repo / branch | `git` from `cwd` | Like a p10k prompt — know your context |
| `*` | git dirty check | Uncommitted state |
| `$0.018/ln` | `total_cost / (added + removed)`, color-tiered | Efficiency dial — high = lots of cost, few lines |
| `cache 98%` | aggregated from JSONL transcript usage | Prompt cache hit rate; higher = cheaper context replay |

## The per-prompt cost meter

This is the unique feature. Existing statuslines show session totals; this one isolates **the current prompt**.

### State

One temp file per session: `/tmp/claude-statusline-${session_id}-promptbaseline`. Holds a single number: `cost.total_cost_usd` at the moment the most recent prompt started.

### Lifecycle (three-state machine)

```
ACTIVE                          FROZEN                           RESET → ACTIVE
─────────                       ─────────                        ──────────────
no marker file                  marker file written              cost grew past marker
delta = cost - baseline         (Stop hook fired)                baseline := marker
ticks up live                   cost not changing                marker deleted
                                delta shows final value          delta = small new value
                                                                 ticks up again
```

Each refresh tick (3s), the statusline:
1. Writes current cost to `lastcost` file (for the Stop hook to read)
2. If marker exists:
   - If `cost > marker` → reset baseline, delete marker (transition to new prompt)
   - Else → leave baseline alone (frozen)
3. Lazy-init baseline if missing
4. `delta = cost - baseline`, render

### Why `Stop` and freeze-marker, not `UserPromptSubmit` and delete-on-reset?

Two failure modes to avoid simultaneously:

1. **Queue race.** `UserPromptSubmit` fires when the user presses Enter, even for prompts that get queued behind a running one. Resetting the baseline then merges the running prompt's tail into the queued prompt's delta. Wrong boundary.
2. **Vanishing total.** Naively deleting the baseline on `Stop` wipes the delta to $0.0000 the instant Claude finishes — the user never gets to read the final cost of the prompt.

The freeze-marker design fixes both. The boundary is "cost grew past where it was when Claude last stopped", which is queue-agnostic AND preserves the final value during the idle window between prompts. Full failure trace and design rationale in [learnings/05](learnings/05-hook-timing-prompt-queue.md).

### Why not detect prompt boundary inside the statusline?

The statusline JSON doesn't expose "is this a new prompt?". You could count user messages in the JSONL transcript, but that's a file read on every render. A hook is cleaner — fires exactly once per response boundary, by definition.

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
