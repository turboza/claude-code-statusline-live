# claude-code-statusline-live

A Claude Code statusline with a **live per-prompt cost meter** — the running cost ticks up in real time while Claude works, then resets when you submit a new prompt.

![cc-statusline-live screenshot](docs/assets/Screenshot%202026-05-23%20at%2014.30.32.png)

```
Sonnet 4.6 | ctx ████░░░░░░ 42% | $4.66 (+$0.2554) | 5h:15% 7d:8%
acme/widget main | $0.018/ln | cache 98%
```

- **Model name shortened** — `claude-sonnet-4-6 (1M context)` → `Sonnet 4.6`
- `$4.66` — running session total (cyan)
- `(+$0.2554)` — what the **current prompt** has spent so far; live-updates every 3s while Claude works; resets when Claude finishes responding. Color-tiered: green <$0.05, yellow <$0.20, red ≥$0.20
- `$0.018/ln` — session cost per line of code changed (efficiency dial, color-tiered)
- `cache 98%` — prompt cache hit rate from the JSONL transcript (higher = cheaper context replay)
- Plus context bar, rate limits (5h / 7d), repo, branch, dirty marker

## Install — paste this into Claude Code

```
Set up claude-code-statusline-live from https://github.com/turboza/claude-code-statusline-live
```

Claude reads the repo, shows you the optional components below, asks what you want, copies the scripts, and merges your settings. No `curl`, no `chmod`, no editing config files by hand. See [INSTALL.md](INSTALL.md) for manual setup.

## Customize by just asking Claude

After install, ask in plain English:

> *"Add the burn-rate widget"* · *"Move rate limits to line 2"* · *"Change colors — green up to 70%, red at 90%"* · *"Drop the dirty `*` indicator"*

Claude discovers the available components and the ANSI safety rules from [CLAUDE.md](CLAUDE.md), so customization won't re-introduce the [terminal corruption bugs](docs/learnings/) the project was designed to avoid.

## Available components

Default install (line 1 + line 2):

| Widget | Sample |
|---|---|
| Model (shortened) | `Sonnet 4.6` |
| Context bar | `ctx ████░░░░░░ 42%` |
| Session cost | `$4.66` |
| Per-prompt delta (color-tiered) | `(+$0.2554)` |
| Rate limits | `5h:15% 7d:8%` |
| Repo + branch | `acme/widget main*` |
| Cost per line (color-tiered) | `$0.018/ln` |
| Cache hit rate | `cache 98%` |

Optional add-ons (ask Claude to include any):

| Component | Sample |
|---|---|
| Burn rate | `0.04$/min` |
| Lines delta | `+312 -87` |
| Net LOC | `net +225` |
| Words written | `~1,840w` |
| API wait ratio | `api 67%` |
| Session level | `Lv2 ⚔` |
| Rate limit countdown | `rl 1h23m` |
| Composite danger | `⚠ DANGER` (only when both ctx and rate are high) |
| CWD | `~/code/widget` |
| Effort / thinking | `[high] [think]` |

Full list with formulas in [CLAUDE.md](CLAUDE.md#available-components-the-menu). Don't see what you want? Ask Claude to invent it — the JSON schema is documented in [docs/learnings/03-statusline-json-schema.md](docs/learnings/03-statusline-json-schema.md).

## Why this exists

Existing tools ([ccstatusline](https://github.com/sirmalloc/ccstatusline), [cc-statusline](https://github.com/chongdashu/cc-statusline)) show session totals but no per-prompt accounting. When Claude burns $0.50 on one prompt it gets lost in the cumulative total. This splits the two so you can spot expensive prompts in real time and adjust.

The other goal was **ANSI-safety**: a previous DIY script corrupted the terminal above the statusline (uppercase letters eaten by stray CSI sequences). This implementation uses a strict single-pass `\033` interpretation strategy. See [docs/learnings/02-ansi-escape-leakage.md](docs/learnings/02-ansi-escape-leakage.md).

## How it works

| File | Role |
|---|---|
| `bin/statusline-command.sh` | The statusline. Reads JSON on stdin, emits 2 lines of styled text. |
| `bin/clear-prompt-baseline.sh` | `UserPromptSubmit` hook. Deletes the per-session baseline file so the next render starts a fresh prompt meter. |
| `settings.example.json` | Snippet to merge into `~/.claude/settings.json`. |

Per-prompt delta via a temp file at `/tmp/claude-statusline-${session_id}-promptbaseline`:
1. User submits prompt → hook deletes the file
2. Next statusline render → no file → write current cost as baseline
3. Subsequent renders → `delta = current_cost - baseline` → show as `(+$X.XXXX)`

Full design in [docs/design.md](docs/design.md).

## Requirements

- `bash` 3.2+ (macOS default works)
- `jq`
- `awk` (system)
- `git` (only if you want repo/branch info)
- Claude Code 2.1.97+ for `refreshInterval` support

## Status

Personal project, used daily. Open-sourcing pending.

## Acknowledgments

This project learned from and was inspired by:

- **[vfmatzkin/claude-statusline](https://github.com/vfmatzkin/claude-statusline)** — the minimal bash-based statusline that proved 8-color ANSI works reliably with Claude Code's terminal. The single-pass escape strategy here was derived from debugging an earlier fork of this approach.
- **[sirmalloc/ccstatusline](https://github.com/sirmalloc/ccstatusline)** — the most actively maintained statusline tool in the ecosystem. The widget catalog and component menu in this project draw heavily from features that ccstatusline pioneered (token speed, block timer, git widget set, `--no-optional-locks`).

If you want a richer, configurable, TUI-driven statusline, use `ccstatusline`. This project exists as a focused, minimal alternative built around one feature those didn't have when this was written: **live per-prompt cost accounting via the `UserPromptSubmit` hook**.

## License

MIT — see [LICENSE](LICENSE).
