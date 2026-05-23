# 05 — Hook timing, queued prompts, and freeze-on-stop

The per-prompt cost meter has three things to get right:

1. **Tick up live** while Claude works on the current prompt
2. **Freeze at the final value** when Claude stops so the user can actually see what the prompt cost
3. **Auto-reset to $0.0000** when the next prompt starts — even if multiple were queued

This was rebuilt twice before landing on a design that handles all three.

## Attempt 1: `UserPromptSubmit` hook (broken on queued prompts)

Reset the baseline when the user presses Enter. Intuitive. But Claude Code fires `UserPromptSubmit` the moment you submit, even if a prompt is already running and yours is just queued. So:

| Time | Event | Cost | Baseline | Delta |
|---|---|---|---|---|
| t=0 | Submit prompt-1 | $4.40 | $4.40 | $0.00 |
| t=5s | Prompt-1 working | $4.50 | $4.40 | $0.10 ✓ |
| t=8s | **Queue prompt-2** | $4.55 | **$4.55** ← reset! | $0.00 ✗ |
| t=12s | Prompt-1 still finishing | $4.60 | $4.55 | $0.05 |
| t=25s | Prompt-2 working | $4.78 | $4.55 | **$0.23 ✗** ← bleeds prompt-1's tail |

Wrong boundary. Discarded.

## Attempt 2: `Stop` hook deletes baseline (broken on freeze)

Move the reset to `Stop` (when Claude finishes responding). The boundary is now correct for queue handling, but a different problem appears: the moment Claude stops, the baseline gets wiped and the **delta jumps to $0.0000 instantly** — the user never sees the final cost of the prompt they just sent. The most valuable read-out (post-prompt total) vanishes.

| Time | Event | Cost | Baseline | Delta |
|---|---|---|---|---|
| t=15s | Prompt-1 working | $4.60 | $4.40 | $0.20 ✓ |
| t=15s | **Stop fires, baseline deleted** | $4.60 | — | — |
| t=15.1s | Render, lazy-init baseline | $4.60 | $4.60 | **$0.0000 ✗** ← can't see prompt-1's total |

Still wrong. The user wants the value to **stick around** so they can read it.

## Attempt 3 (final): freeze marker + auto-detect-new-prompt

The fix is to separate "Claude stopped" from "new prompt started." Three files now coordinate the hook and the statusline:

| File | Written by | Read by | Purpose |
|---|---|---|---|
| `lastcost` | statusline every render | Stop hook | Current `cost.total_cost_usd` snapshot |
| `stopmarker` | Stop hook | statusline | Cost at the moment Claude last stopped |
| `promptbaseline` | statusline | statusline | Cost at the start of the current prompt |

**State machine:**

```
  no marker     ────────────────────►   ACTIVE
                                        delta = cost - baseline, ticks up
                                        │
                                        │ Stop hook copies lastcost → marker
                                        ▼
  marker present, cost == marker ───►   FROZEN
                                        delta unchanged from final value
                                        │
                                        │ cost grows past marker
                                        ▼ (Claude is working again on a new prompt)
  marker present, cost > marker  ───►   RESET
                                        baseline := marker
                                        delete marker
                                        delta = cost - baseline = small new value
                                        │
                                        ▼ (continues ticking up = back to ACTIVE)
```

**Why this works:**

- **Freeze.** During the marker's life, the cost isn't changing (Claude isn't working), so `delta = current - baseline` keeps emitting the same final value. The user sees what the prompt cost.
- **No `UserPromptSubmit` needed.** The next-prompt signal is "cost grew past the stop point". That can only happen when Claude is processing again — queue position doesn't matter.
- **Queue safe.** Queuing prompt-2 during prompt-1 does nothing. Only when prompt-1 finishes → Stop fires → marker recorded → prompt-2 starts → cost grows → reset.

**Full lifecycle trace:**

| Time | Event | Cost | Baseline | Marker | Delta shown |
|---|---|---|---|---|---|
| t=0 | Fresh session, first render | $4.00 | $4.00 (lazy-init) | — | $0.0000 |
| t=5s | Prompt-1 working | $4.10 | $4.00 | — | $0.10 ✓ |
| t=10s | Prompt-1 working | $4.20 | $4.00 | — | $0.20 ✓ |
| t=12s | User **queues** prompt-2 (no event) | $4.20 | $4.00 | — | $0.20 |
| t=15s | Prompt-1 done, Stop fires | $4.20 | $4.00 | **$4.20** | $0.20 ✓ frozen |
| t=20s | Idle | $4.20 | $4.00 | $4.20 | $0.20 ✓ still frozen |
| t=22s | Prompt-2 starts processing | $4.22 | **$4.20** ← reset | — deleted | $0.02 ✓ new prompt |
| t=25s | Prompt-2 working | $4.30 | $4.20 | — | $0.10 ✓ |
| t=30s | Prompt-2 done, Stop fires | $4.30 | $4.20 | $4.30 | $0.10 ✓ frozen |

## Implementation notes

- **Statusline writes `lastcost` on every render.** Hooks don't get cost in their stdin JSON, so we use a file as the IPC.
- **Hook falls back to an empty marker** if `lastcost` doesn't exist yet (e.g. Stop fires before any statusline render — rare but possible). Next render fills it in.
- **`awk "BEGIN { exit !($cost > $stop_cost) }"`** for the comparison — bash arithmetic doesn't handle decimals; awk does.
- **Three temp files per session.** Cleanup happens implicitly on `/tmp` rotation; not worth a session-end hook.

## When the marker doesn't get cleared

- **User cancels with Esc.** Some Claude Code versions fire `Stop` on cancel, some don't. If `Stop` doesn't fire, the marker stays from the previous prompt and the statusline shows the last frozen value. When the next prompt's cost grows past the stale marker, things self-correct. Worst case: one prompt's delta is slightly inflated. Acceptable.
- **Crash or process kill.** `/tmp` cleans on reboot. Stale files between sessions are namespaced by `session_id` so they don't interfere.
