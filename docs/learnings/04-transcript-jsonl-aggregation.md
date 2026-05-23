# 04 — Reading the JSONL transcript for richer metrics

## What it unlocks

The statusline JSON exposes session totals (`cost.total_cost_usd`, `context_window.used_percentage`), but a lot of useful per-call detail lives only in the transcript file:

- **Cache hit rate** — `cache_read_input_tokens / total` per assistant message
- **Token speed** — tokens per second over a rolling window
- **Compaction count** — how many times context was compressed
- **Subagent activity** — agent IDs referenced in tool calls
- **Per-prompt token spend** — sum tokens between user message boundaries

Claude Code passes the transcript path to the statusline as `.transcript_path` in the JSON input. The file is JSONL (one JSON object per line).

## Structure of a transcript line

Each line is roughly:

```json
{
  "type": "assistant",
  "uuid": "...",
  "timestamp": "...",
  "message": {
    "role": "assistant",
    "usage": {
      "input_tokens": 362,
      "cache_creation_input_tokens": 445913,
      "cache_read_input_tokens": 19490011,
      "output_tokens": 845
    },
    "content": [...]
  }
}
```

User messages, tool results, and system events have different shapes — always `select(.message.usage?)` before reading `.message.usage` to filter only the assistant turns that actually report token usage.

## Cache rate query (reference implementation)

```bash
jq -rs '
  [.[] | select(.message.usage?) | .message.usage] as $u
  | (($u | map(.input_tokens // 0) | add) // 0) as $i
  | (($u | map(.cache_creation_input_tokens // 0) | add) // 0) as $cc
  | (($u | map(.cache_read_input_tokens // 0) | add) // 0) as $cr
  | ($i + $cc + $cr) as $total
  | if $total > 0 then (($cr / $total) * 100 | round) else empty end
' "$transcript_path"
```

Returns an integer percentage. Use `// 0` defaults so missing fields don't crash the pipeline. `select(.message.usage?)` with the `?` keeps jq quiet when a line has no `.message`.

## Cache rate interpretation

| Rate | Meaning |
|---|---|
| **80%+** | Prompt cache is doing its job; most context replays cheaply |
| **50–80%** | Mixed — some fresh content per turn |
| **<50%** | Lots of cache misses; long-running sessions where each turn churns context, or large fresh tool outputs |

A long Claude Code session against an established codebase typically lands at 95%+ because the system prompt and most files are stable. A short one-shot prompt with a big tool output can be lower.

## Performance

`jq -rs` slurps the whole JSONL into one array. On a 2.4 MB transcript with ~600 assistant turns this takes ~20 ms — fast enough to recompute on every statusline render (every 3 seconds). If transcripts ever blow past 50 MB, switch to streaming with `jq --stream` or cache the result with mtime invalidation.

## Why `jq -rs` works with a filename

`jq -s` slurps stdin OR a file argument into a single array. When you pass `"$transcript_path"` after the filter, jq treats each JSON value (one per line) as an array element, so `.[]` iterates over them. This is the standard pattern for processing JSONL files with jq.

## Adjacent metrics worth building from the same source

These all live in the transcript JSONL. Implementation pattern is the same — extract `.message.usage` (or other fields), aggregate, render.

| Metric | jq aggregation |
|---|---|
| Total output tokens | `[.[] | select(.message.usage?) | .message.usage.output_tokens] | add` |
| Words written (≈) | output tokens × 0.75 |
| Avg tokens/turn | output_tokens sum / count of assistant messages |
| Compaction count | `[.[] | select(.type == "summary")] | length` (if Claude Code emits this) |
| Session duration | `last.timestamp - first.timestamp` |
| Most recent turn time | `[.[].timestamp] | max` |

## Caveats

- Transcript path can be missing on first render of a brand-new session — always guard with `[ -n "$transcript_path" ] && [ -f "$transcript_path" ]`.
- The JSONL is append-only during a live session, so reading it is safe even mid-write (you get whatever lines are flushed).
- Streamed lines can include partial JSON; the `?` operator silently drops malformed entries, which is the desired behavior for a status display.
