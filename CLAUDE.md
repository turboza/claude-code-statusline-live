# CLAUDE.md

Guidance for Claude Code working in this repo or installing it for a user.

## What this is

A two-line statusline script for Claude Code with a live per-prompt cost meter. Three working files:

- `bin/statusline-command.sh` — main script (bash + jq + awk)
- `bin/clear-prompt-baseline.sh` — `UserPromptSubmit` hook that resets the per-prompt baseline
- `settings.example.json` — Claude Code config snippet

---

## Setup workflow (when a user asks you to install this)

If the user pastes this repo URL and asks to set it up:

1. **Show them the default + the component menu below.** Tell them what the default install gives (line 1: model · ctx · cost · rate limits · line 2: repo/branch · $/ln) and offer to add any optional components from the menu.
2. **Ask which extras they want.** Use `AskUserQuestion` if multiple choices help, otherwise list and let them pick freely.
3. **Install:**
   - Clone or download into a working dir (suggest `~/code/cc-statusline-live`)
   - Copy `bin/*.sh` to `~/.claude/`
   - `chmod +x` both scripts
   - Merge `settings.example.json` into `~/.claude/settings.json` — **merge, do not replace** (preserve existing hooks like `Stop`)
   - If they asked for optional components, edit `~/.claude/statusline-command.sh` to add them (see Component implementation patterns below)
4. **Tell them how to verify** (start new session, send a prompt, watch `(+$)` tick up) and remind them they can keep asking you to customize further.

If the user later asks for changes to the statusline ("add X widget", "move Y to line 2", "change colors"), edit `~/.claude/statusline-command.sh` directly. Don't re-clone the repo — their local copy is the source of truth post-install.

---

## Available components (the menu)

Each is a small addition users can ask for. Default install is line 1 (model · ctx · cost · rate limits) + line 2 (repo branch · $/ln). Everything else here is optional.

### Already in the default install

| Widget | Sample | What it shows |
|---|---|---|
| Model (shortened) | `Sonnet 4.6` | `model.display_name` stripped of `(1M context)` suffix and mapped to friendly short forms via `short_model()` |
| Context bar | `ctx ████░░░░░░ 42%` | Context % with green→yellow→red threshold colors |
| Session cost | `$4.66` | Cumulative session cost, cyan |
| Per-prompt delta | `(+$0.2554)` | Live cost of current prompt. Color-tiered: green <$0.05, yellow <$0.20, red ≥$0.20. Baseline reset by `Stop` hook (see learning 05) |
| Rate limits | `5h:15% 7d:8%` | 5-hour and 7-day buckets, color-tiered |
| Repo + branch | `acme/widget main*` | Parsed from `git remote`; `*` = dirty |
| Cost per line | `$0.018/ln` | Session cost ÷ lines changed. Color-tiered: green <$0.01, yellow <$0.05, red ≥$0.05 (high = inefficient) |
| Cache hit rate | `cache 98%` | `cache_read / (input + cache_creation + cache_read)` aggregated from the JSONL transcript. Color-tiered: green ≥80%, yellow ≥50%, dim below |

### Optional add-ons users can request

| Component | Sample addition | Formula |
|---|---|---|
| **Burn rate** | `0.04$/min` | `total_cost_usd / (total_duration_ms/60000)` |
| **Lines delta** | `+312 -87` | `total_lines_added` and `total_lines_removed` shown separately |
| **Net LOC** | `net +225` | `lines_added - lines_removed` |
| **Words written** | `~1,840w` | `total_output_tokens / 0.75` |
| **API wait ratio** | `api 67%` | `total_api_duration_ms / total_duration_ms` |
| **Session level** | `Lv2 ⚔` | Bucketed cost tier (Lv1: <$0.10, Lv2: <$0.50, Lv3: <$2, Lv4: <$5, Lv5: ≥$5) |
| **Rate limit countdown** | `rl 1h23m` | Time until 5h bucket resets (only shows when >50% used) |
| **Composite danger** | `⚠ DANGER` | Only renders when ctx ≥ 80% AND rate ≥ 70% |
| **CWD** | `~/code/widget` | Workspace dir with `~` abbreviation |
| **Effort / thinking** | `[high] [think]` | From `effort.level` and `thinking.enabled` (already in script, hidden when null) |
| **Voice mode** | `🎤 on` | From `~/.claude/settings.json` `voiceEnabled` |

### Component implementation patterns

When adding a component to `~/.claude/statusline-command.sh`:

1. **Extract the field** near the top, alongside existing `jq_get` calls. Use `// empty` fallback so missing fields are null-safe.
2. **Build the segment string** in the right place — line 1 segments go in the `segments+=()` array, line 2 additions go into the `line2` variable.
3. **Use existing color variables.** Don't introduce truecolor escapes (see ANSI rules below).
4. **Wrap in `if [ -n "$value" ]`** so the segment hides cleanly when the field is empty.
5. **Test by piping mock JSON** into the script (see Testing locally below).

---

## Hard rules (learned the hard way)

These come from real corruption bugs. Full stories in [`docs/learnings/`](docs/learnings/).

1. **ANSI escape codes must follow a strict single-pass interpretation.** Store colors as literal `\033[Nm` strings in single-quoted variables. Never pass them through `printf`'s format string. One final `printf '%b\033[0m\n' "$result"` at the end interprets escapes exactly once. Mixing real ESC bytes with literal `\033` strings causes unterminated CSI sequences that eat uppercase letters from the line above.

2. **Avoid 24-bit truecolor (`\033[38;2;R;G;Bm`).** Claude Code's internal terminal parser does not handle it reliably. Stick to the 8-color palette (`\033[31m` … `\033[37m`) and `\033[2m` (dim).

3. **Run `git` with `--no-optional-locks`.** Status checks fired on the statusline timer can race with normal git operations on `.git/index.lock`. Every git call in this script uses this flag.

4. **Block characters `█░` are a suspected (not confirmed) DEC Special Graphics trigger.** If terminal corruption returns, replace them with plain ASCII (`#`/`-`) before assuming other root causes.

5. **The corruption you can highlight away is GPU-renderer, not ANSI.** If garbled text becomes readable when selected, that's xterm.js glyph-atlas corruption — fix is editor/terminal `terminal.integrated.gpuAcceleration: "off"`, not anything in this script.

---

## Per-prompt cost mechanics

The meter has three states: **active** (ticking up), **frozen** (Claude stopped, showing final value), **reset** (new prompt detected, baseline replaced).

Three temp files coordinate the `Stop` hook and the statusline:

| File | Written by | Purpose |
|---|---|---|
| `${prefix}-lastcost` | statusline (every render) | Hooks can't see cost; this file is the IPC bridge |
| `${prefix}-stopmarker` | Stop hook | Cost at the moment Claude last stopped. Presence = frozen state |
| `${prefix}-promptbaseline` | statusline | Cost at the start of the current prompt |

Where `${prefix} = /tmp/claude-statusline-${session_id:-default}`.

**State machine** (see [docs/learnings/05](docs/learnings/05-hook-timing-prompt-queue.md) for the full trace):

- **No marker** → active. `delta = cost - baseline` ticks up.
- **Marker present, cost == marker** → frozen. Cost isn't growing, so the displayed delta stays at the prompt's final value. User can read it.
- **Marker present, cost > marker** → new prompt has started (cost can only grow when Claude is processing). Reset: `baseline := marker`, delete marker, delta restarts at the new prompt's tiny initial value.

**Hook rule:** use `Stop`. Do NOT use `UserPromptSubmit` — queuing a prompt while one runs would reset the baseline mid-prompt-1 and merge prompt-1's tail into prompt-2.

If you change this, keep it stateless from the statusline's perspective — never write divergent per-session state from the statusline itself beyond these three temp files.

---

## Confirmed Claude Code statusline JSON fields

From upstream research (see `docs/learnings/03-statusline-json-schema.md`):

- `model.id`, `model.display_name`
- `session_id`, `version`
- `cwd`, `workspace.current_dir`, `workspace.project_dir`, `workspace.git_worktree`
- `context_window.{used_percentage, remaining_percentage, context_window_size, current_usage, total_input_tokens, total_output_tokens}`
- `cost.{total_cost_usd, total_duration_ms, total_api_duration_ms, total_lines_added, total_lines_removed}`
- `rate_limits.{five_hour, seven_day, weekly_sonnet, weekly_opus}.{used_percentage, resets_at}`

Fields NOT in the confirmed schema (treat as best-effort, null-guard them):
- `workspace.repo.owner` / `workspace.repo.name` — parse from `git remote get-url origin` instead
- `effort.level`, `thinking.enabled` — present in some versions

## Style

- Single quotes for ANSI literal strings
- Two-space indent in shell
- Comments explain WHY (e.g. why single-pass), not WHAT
- Keep dependencies minimal: bash, jq, awk, git. No `bc`, no Node, no Python

## Testing locally

```bash
echo '{"session_id":"test","model":{"display_name":"claude-sonnet-4-6"},"workspace":{"current_dir":"'"$PWD"'"},"context_window":{"used_percentage":42},"cost":{"total_cost_usd":0.18,"total_lines_added":48,"total_lines_removed":12}}' | bin/statusline-command.sh
```

Iterate, observe stdout, verify no stray ESC bytes get printed. If `cat -v` shows anything other than `^[[Nm` patterns, something is wrong.
