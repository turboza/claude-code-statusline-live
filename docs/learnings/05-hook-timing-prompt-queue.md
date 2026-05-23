# 05 — Hook timing, queued prompts, and the cost of cleverness

The per-prompt cost meter went through two designs. The simpler one shipped. This is the story of why — and the trap of optimizing for an edge case.

## What we want

1. **Tick up live** while Claude works on the current prompt
2. **Reset** to $0.0000 when the next prompt starts

A natural third want — **freeze the final value after Claude stops so you can read it** — turns out to drive most of the complexity. Skip it and the design collapses to ~10 lines of bash.

## v1 — UserPromptSubmit + delete baseline (shipped)

The simple version. One temp file, one hook.

```
UserPromptSubmit fires (user pressed Enter)
  └─► rm -f baseline
      └─► next statusline render:
          ├── baseline missing? → lazy-init at current cost
          └── delta = current - baseline → tick up
```

Pros:
- Trivial to debug. Three files in `/tmp`? Try `cat`.
- No coordination between hook and statusline beyond "does this file exist."
- Stateless from the statusline's perspective (just read, lazy-init, subtract).

Cons (known, accepted):
- **Queue race.** If you queue prompt-2 while prompt-1 is still running, `UserPromptSubmit` fires immediately, baseline resets mid-prompt-1, prompt-1's tail bleeds into prompt-2's delta.
- **Vanishing total after Stop.** When the prompt finishes, the delta keeps showing — but the moment you submit the next prompt, the hook wipes the baseline. The "final cost of the last prompt" only persists during the idle window between prompts.

For a daily-driver tool used by one developer who mostly waits for Claude before typing the next prompt, both downsides are tolerable.

## v2 — Stop hook with freeze-marker (built, reverted)

The "fix everything" version. Three temp files, two state transitions, one state machine.

```
ACTIVE                          FROZEN                           RESET → ACTIVE
─────────                       ─────────                        ──────────────
no marker file                  marker file written              cost grew past marker
delta = cost - baseline         (Stop hook fired)                baseline := marker
ticks up live                   cost not changing                marker deleted
                                delta shows final value          delta = small new value
                                                                 ticks up again
```

Files:
- `lastcost` — current cost, written every render (hook IPC bridge)
- `stopmarker` — cost at moment of last Stop; presence = frozen state
- `promptbaseline` — start-of-current-prompt cost

Why this is "correct":
- **Queue-safe.** New-prompt signal is "cost grew past the last stop point" — only happens when Claude is processing, regardless of queue position.
- **Final value preserved.** Marker keeps the delta frozen during idle so you can read what the prompt cost.

Why it was reverted:
1. **Debugging cost.** When the cost meter misbehaves, the failure mode is opaque. Is `lastcost` stale? Is `stopmarker` empty? Did the hook fire? Each file's state matters and they all interact. The simple version has one file you can `cat`.
2. **Hook caching gotcha.** Claude Code caches hook config at session start. Changing settings mid-session (which the project's own iteration loop does constantly) means the hook you THINK is running isn't. The complex design's failure under cached settings looks identical to "the design is broken" — wasted debugging cycles.
3. **The edge case wasn't worth it.** In daily use, the queue race triggers maybe once per dozen sessions. The vanishing final-value issue gets solved socially: you glance at the meter right before the next prompt, or after the auto-update tick lands post-Stop.

The "correct" design lost to the "debuggable" one. Lesson: optimize for the failure-recovery loop, not the happy path.

## Failure traces (for reference, in case anyone tries again)

### v1 queue race

| Time | Event | Cost | Baseline | Delta |
|---|---|---|---|---|
| t=0 | Submit prompt-1 | $4.40 | $4.40 | $0.00 |
| t=5s | Prompt-1 working | $4.50 | $4.40 | $0.10 ✓ |
| t=8s | **Queue prompt-2** | $4.55 | **$4.55** ← reset! | $0.00 ✗ |
| t=12s | Prompt-1 finishing | $4.60 | $4.55 | $0.05 |
| t=25s | Prompt-2 working | $4.78 | $4.55 | **$0.23 ✗** ← bleeds prompt-1's tail |

### v2 cached-settings failure (what actually killed it)

| State | Observed | Expected |
|---|---|---|
| Settings.json | `Stop` hook configured | should fire on response complete |
| `stopmarker` file | does not exist | should exist after first prompt |
| Baseline | `0` (initial lazy-init) | should be ~current cost minus last prompt |
| Display | `$2.66 (+$2.6558)` | `$2.66 (+$0.XX)` |

Root cause: Claude Code cached the previous `UserPromptSubmit` config when the session started. Mid-session edit to `Stop` didn't apply until restart. The complex design has no way to surface this; it just silently shows wrong numbers and the user thinks the freeze-marker logic is broken.

The simple v1 design has the same problem (hook config caching) but the failure mode is obvious: the baseline file is never deleted, so the delta keeps growing as the session goes on. Easier to notice and easier to fix (`rm` the file, restart Claude Code).

## If you ever revisit v2

- Move all three files under one directory `/tmp/claude-statusline-${session_id}/` so cleanup and inspection are atomic.
- Log every state transition to a debug file with timestamps when an env var is set.
- Add a self-test mode that simulates the full lifecycle from CLI flags.
- Have the statusline detect "hook hasn't fired this session" (`stopmarker never seen in N renders post-cost-growth`) and surface a warning. That alone would have saved the debug session that triggered this revert.

But honestly: probably don't. The simpler version is fine.
