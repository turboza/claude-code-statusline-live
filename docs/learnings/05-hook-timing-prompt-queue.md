# 05 — Hook timing: why `Stop` beats `UserPromptSubmit` for per-prompt cost

## The wrong choice

The first implementation reset the per-prompt baseline on `UserPromptSubmit`. Intuitive: "user submits a prompt → start a new cost meter." But Claude Code lets you **queue prompts while one is still running**, and `UserPromptSubmit` fires the moment you press Enter — not when the queued prompt actually starts processing.

### Failure trace

| Time | Event | Cost | Baseline | Delta shown |
|---|---|---|---|---|
| t=0 | User submits prompt-1 | $4.40 | $4.40 | $0.00 |
| t=5s | Claude working | $4.50 | $4.40 | **$0.10** ← correct |
| t=8s | User **queues** prompt-2 while prompt-1 is still running | $4.55 | **$4.55** ← reset! | $0.00 |
| t=12s | Prompt-1 still finishing | $4.60 | $4.55 | $0.05 |
| t=15s | Prompt-1 finishes, prompt-2 starts | $4.62 | $4.55 | $0.07 |
| t=25s | Prompt-2 working | $4.78 | $4.55 | **$0.23** ← wrong: includes $0.05 of prompt-1's tail |

The delta now reads "cost since you queued prompt-2", not "cost of prompt-2". Anything Claude spent between queuing and the prompt-1 completion bleeds into prompt-2's number.

## The fix: switch to `Stop`

The clean boundary between prompts is "when Claude stops responding". That's exactly what `Stop` fires on.

### Corrected trace

| Time | Event | Cost | Baseline | Delta shown |
|---|---|---|---|---|
| t=0 | Session starts, no baseline yet | $4.40 | — | — |
| t=1s | First render, lazy-init baseline | $4.40 | $4.40 | $0.0000 |
| t=5s | Claude working on prompt-1 | $4.50 | $4.40 | $0.10 ✓ |
| t=8s | User queues prompt-2 | $4.55 | $4.40 | $0.15 ✓ |
| t=15s | Prompt-1 finishes → `Stop` fires → baseline cleared | $4.62 | — | — |
| t=15.1s | Next render, lazy-init baseline | $4.62 | $4.62 | $0.0000 |
| t=25s | Prompt-2 working | $4.78 | $4.62 | $0.16 ✓ |

Now the delta represents exactly one prompt's worth of work, regardless of how many prompts were queued ahead.

## Implementation notes

- **Co-locate with existing `Stop` hooks.** Most users already have a `Stop` hook (notification sound, transcript copy, etc.). Add the baseline-clear command as a second entry in the same hook block — don't create a competing top-level entry.
- **Keep lazy-init in the statusline.** The script checks if the baseline file exists and writes it if not. This handles the very first render of a session (before any `Stop` has fired) without special-casing.
- **Don't add a `UserPromptSubmit` hook for this.** It would re-introduce the queue race. The temptation is to "reset eagerly on submit" — resist it.

## When this matters

This bug only manifests if you actually queue prompts. Users who wait for Claude to finish before typing the next prompt never see it. But for users who type ahead aggressively (planning, brainstorming, working through a long task list), the per-prompt cost number was meaningless under the old hook.

## Adjacent: what `Stop` doesn't catch

- **User cancels with Esc mid-response.** Some Claude Code versions fire `Stop` on cancel, some don't. Empirically: not a problem in practice because the next `Stop` (after the next prompt finishes) will reset the baseline anyway.
- **Subagent boundaries.** A long prompt that spawns a subagent gets ONE `Stop` at the end. The delta includes the subagent's cost. This is the correct behavior — from the user's POV it was all one prompt.
- **Compaction events.** Auto-compaction adds cost but no `Stop`. The delta will reflect that cost as part of the current prompt, which is also correct (you asked for the work that triggered compaction).
