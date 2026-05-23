# 03 — Claude Code statusline JSON schema (confirmed fields)

Captured from upstream research and live JSON capture, May 2026. Schema is not stably documented; if your script needs a field, the only reliable approach is to write the JSON to a file and inspect it:

```bash
# Drop this at the top of your statusline script temporarily
input=$(cat); echo "$input" > /tmp/claude-statusline-debug.json
# Then trigger a response and run: jq '.' /tmp/claude-statusline-debug.json
```

## Confirmed fields (v1.2.80+ / late May 2026)

### Model & session
- `model.id`
- `model.display_name`
- `session_id`
- `version`

### Workspace
- `cwd`
- `workspace.current_dir`
- `workspace.project_dir`
- `workspace.git_worktree`

### Context window
- `context_window.used_percentage`
- `context_window.remaining_percentage`
- `context_window.context_window_size`
- `context_window.current_usage`
- `context_window.total_input_tokens` *(session-cumulative, not snapshot — see caveat below)*
- `context_window.total_output_tokens` *(same caveat)*

### Cost
- `cost.total_cost_usd`
- `cost.total_duration_ms`
- `cost.total_api_duration_ms`
- `cost.total_lines_added`
- `cost.total_lines_removed`

### Rate limits
- `rate_limits.five_hour.used_percentage`
- `rate_limits.five_hour.resets_at`
- `rate_limits.seven_day.used_percentage`
- `rate_limits.seven_day.resets_at`
- `rate_limits.weekly_sonnet.used_percentage` *(Pro/Max plans)*
- `rate_limits.weekly_opus.used_percentage` *(Pro/Max plans)*

## Caveats

- **`total_input_tokens` / `total_output_tokens`** are session-cumulative totals, not a current-context snapshot. For a context bar, use `used_percentage`. Confirmed in anthropics/claude-code#13783.
- **`rate_limits.*` fields are only populated on Pro/Max plans.** Absent on API/enterprise. Scripts should use `// "N/A"` or `// empty` null-fallback patterns:
  ```bash
  jq -r '.rate_limits.five_hour.used_percentage // empty'
  ```
- **`transcript_path`** is sometimes present and points at the session JSONL file. Useful for counting user messages if you need richer prompt-boundary detection.

## Unconfirmed / version-dependent fields

These appeared in some scripts but are NOT in the upstream confirmed schema. Null-guard them and have a fallback:

- `workspace.repo.owner` / `workspace.repo.name` — **parse from `git remote get-url origin` instead.**
- `effort.level`
- `thinking.enabled`

## Capturing live JSON

Easiest debugging move when adding a new widget:

```bash
# 1. Edit your statusline script, prepend:
input=$(cat)
echo "$input" > /tmp/claude-statusline-debug.json

# 2. Trigger any Claude Code response (sends one statusline render)

# 3. Inspect:
jq '.' /tmp/claude-statusline-debug.json
jq 'paths(scalars) | join(".")' /tmp/claude-statusline-debug.json  # list all field paths
```

The schema can drift with Claude Code updates. Re-capture after major version bumps.
