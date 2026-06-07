#!/usr/bin/env bash
# claude-statusline — mirrors the user's Powerlevel10k prompt segments
# (dir + vcs) plus Claude-specific info (model, context %, rate limits).
#
# Escape-code strategy: keep ALL color codes as literal `\033[Nm` strings
# until the very last `printf '%b'` so there's exactly one interpretation
# pass. Avoids the mixed-real/literal ESC-byte bug that corrupts the
# terminal above the statusline.

input=$(cat)

jq_get() { jq -r "$1 // empty" <<<"$input"; }

# ── colors (literal strings, interpreted only by final printf %b) ─────────────
DIM='\033[2m'
RESET='\033[0m'
CYAN='\033[36m'
YELLOW='\033[33m'
GREEN='\033[32m'
RED='\033[31m'
MAGENTA='\033[35m'
BLUE='\033[34m'

# ── extract data from Claude Code JSON ────────────────────────────────────────
model=$(jq_get '.model.display_name')
cwd=$(jq_get '.workspace.current_dir')
used_pct=$(jq_get '.context_window.used_percentage')
five_hr_pct=$(jq_get '.rate_limits.five_hour.used_percentage')
seven_day_pct=$(jq_get '.rate_limits.seven_day.used_percentage')
five_hr_reset=$(jq_get '.rate_limits.five_hour.resets_at')
seven_day_reset=$(jq_get '.rate_limits.seven_day.resets_at')
effort=$(jq_get '.effort.level')
thinking=$(jq_get '.thinking.enabled')
cost=$(jq_get '.cost.total_cost_usd')
lines_added=$(jq_get '.cost.total_lines_added')
lines_removed=$(jq_get '.cost.total_lines_removed')
session_id=$(jq_get '.session_id')
transcript_path=$(jq_get '.transcript_path')

# Shorten model.display_name. Strips trailing "(1M context)" style suffixes
# (ccstatusline-style) and maps the long Anthropic identifiers to friendly
# short forms — "claude-sonnet-4-6" → "Sonnet 4.6".
short_model() {
  local n="${1%% (*}"            # strip "(1M context)" etc.
  n="${n#claude-}"
  case "$n" in
    opus-4-7*|*Opus*4.7*)     echo "Opus 4.7" ;;
    opus-4-6*|*Opus*4.6*)     echo "Opus 4.6" ;;
    sonnet-4-6*|*Sonnet*4.6*) echo "Sonnet 4.6" ;;
    sonnet-4-5*|*Sonnet*4.5*) echo "Sonnet 4.5" ;;
    haiku-4-5*|*Haiku*4.5*)   echo "Haiku 4.5" ;;
    *) echo "$1" | sed 's/ *(.*)$//' ;;
  esac
}

# Compact human duration from a minute count: "6d3h", "4h32m", "12m".
fmt_time() {
  local m="$1"
  [ -z "$m" ] && return
  if   [ "$m" -ge 1440 ]; then echo "$((m / 1440))d$(( (m % 1440) / 60 ))h"
  elif [ "$m" -ge 60 ];   then echo "$((m / 60))h$((m % 60))m"
  else                         echo "${m}m"
  fi
}

segments=()

# ── model (magenta) ───────────────────────────────────────────────────────────
if [ -n "$model" ]; then
  model_short=$(short_model "$model")
  seg="${MAGENTA}${model_short}${RESET}"
  [ -n "$effort" ]         && seg="${seg} ${DIM}[${effort}]${RESET}"
  [ "$thinking" = "true" ] && seg="${seg} ${DIM}[think]${RESET}"
  segments+=("$seg")
fi

# ── context bar ───────────────────────────────────────────────────────────────
if [ -n "$used_pct" ]; then
  used_int=$(printf '%.0f' "$used_pct")
  bar_width=10
  filled=$(( used_int * bar_width / 100 ))
  [ "$filled" -gt "$bar_width" ] && filled=$bar_width
  empty=$(( bar_width - filled ))
  bar=""
  for ((i=0; i<filled; i++)); do bar="${bar}█"; done
  for ((i=0; i<empty;  i++)); do bar="${bar}░"; done
  if   [ "$used_int" -ge 85 ]; then color=$RED
  elif [ "$used_int" -ge 60 ]; then color=$YELLOW
  else                               color=$GREEN
  fi
  segments+=("${DIM}ctx${RESET} ${color}${bar}${RESET} ${DIM}${used_int}%${RESET}")
fi

# ── cost (line 1) ─────────────────────────────────────────────────────────────
cpl_seg=""
if [ -n "$cost" ]; then
  cost_fmt=$(printf '%.2f' "$cost")
  seg="${DIM}\$${RESET}${CYAN}${cost_fmt}${RESET}"

  # per-prompt cost: baseline reset by UserPromptSubmit hook
  # (~/.claude/clear-prompt-baseline.sh deletes this file each prompt).
  # Lazy-init at current cost if missing, so a brand-new session works
  # without any hook event having fired yet.
  baseline_file="/tmp/claude-statusline-${session_id:-default}-promptbaseline"
  if [ ! -f "$baseline_file" ]; then
    printf '%s' "$cost" > "$baseline_file"
  fi
  baseline=$(cat "$baseline_file" 2>/dev/null || echo "$cost")
  delta=$(awk "BEGIN { d = $cost - $baseline; printf \"%.4f\", (d > 0 ? d : 0) }")
  if   awk "BEGIN { exit !($delta >= 0.20) }"; then delta_color=$RED
  elif awk "BEGIN { exit !($delta >= 0.05) }"; then delta_color=$YELLOW
  else                                              delta_color=$GREEN
  fi
  seg="${seg} ${DIM}(+\$${RESET}${delta_color}${delta}${DIM})${RESET}"

  segments+=("$seg")

  # cost-per-line (for line 2) — green/yellow/red by efficiency
  total_lines=$(( ${lines_added:-0} + ${lines_removed:-0} ))
  if [ "$total_lines" -gt 0 ]; then
    cpl=$(awk "BEGIN { printf \"%.3f\", $cost / $total_lines }")
    if   awk "BEGIN { exit !($cpl >= 0.05) }"; then cpl_color=$RED
    elif awk "BEGIN { exit !($cpl >= 0.01) }"; then cpl_color=$YELLOW
    else                                            cpl_color=$GREEN
    fi
    cpl_seg="${DIM}\$${RESET}${cpl_color}${cpl}${DIM}/ln${RESET}"
  fi
fi

# ── git / vcs — second line ───────────────────────────────────────────────────
line2=""
if [ -n "$cwd" ] && git -C "$cwd" --no-optional-locks rev-parse --git-dir >/dev/null 2>&1; then
  branch=$(git -C "$cwd" --no-optional-locks symbolic-ref --short HEAD 2>/dev/null \
           || git -C "$cwd" --no-optional-locks rev-parse --short HEAD 2>/dev/null)
  dirty=$(git -C "$cwd" --no-optional-locks status --porcelain 2>/dev/null | grep -c . || true)
  remote_url=$(git -C "$cwd" --no-optional-locks remote get-url origin 2>/dev/null || true)
  repo_owner="" repo_name=""
  if [[ "$remote_url" =~ github\.com[:/]([^/]+)/([^/.]+) ]]; then
    repo_owner="${BASH_REMATCH[1]}"
    repo_name="${BASH_REMATCH[2]}"
  fi
  if [ -n "$repo_owner" ] && [ -n "$repo_name" ]; then
    line2="${CYAN}${repo_owner}/${repo_name}${RESET}"
  fi
  if [ -n "$branch" ]; then
    [ -n "$line2" ] && line2="${line2} "
    line2="${line2}${BLUE}${branch}${RESET}"
    [ "$dirty" -gt 0 ] && line2="${line2}${YELLOW}*${RESET}"
  fi
fi
if [ -n "$cpl_seg" ]; then
  [ -n "$line2" ] && line2="${line2} ${DIM}|${RESET} "
  line2="${line2}${cpl_seg}"
fi

# ── cache rate (line 2) ───────────────────────────────────────────────────────
# Aggregates assistant message usage from the JSONL transcript:
#   cache_read / (input + cache_creation + cache_read)
# Higher = more context served from prompt cache (cheaper, faster).
#
# Includes subagent transcripts — when Task tool spawns a subagent, its
# transcript lives at {transcript_path%.jsonl}/subagents/agent-*.jsonl
# and contains its own .message.usage blocks. Excluding them undercounts
# real work substantially (subagents can do 20×+ the input tokens of the
# main session).
if [ -n "$transcript_path" ] && [ -f "$transcript_path" ]; then
  transcripts=("$transcript_path")
  subagent_dir="${transcript_path%.jsonl}/subagents"
  if [ -d "$subagent_dir" ]; then
    for f in "$subagent_dir"/agent-*.jsonl; do
      [ -f "$f" ] && transcripts+=("$f")
    done
  fi
  cache_rate=$(jq -rs '
    [.[] | select(.message.usage?) | .message.usage] as $u
    | (($u | map(.input_tokens // 0) | add) // 0) as $i
    | (($u | map(.cache_creation_input_tokens // 0) | add) // 0) as $cc
    | (($u | map(.cache_read_input_tokens // 0) | add) // 0) as $cr
    | ($i + $cc + $cr) as $total
    | if $total > 0 then (($cr / $total) * 100 | round) else empty end
  ' "${transcripts[@]}" 2>/dev/null)
  if [ -n "$cache_rate" ]; then
    if   [ "$cache_rate" -ge 80 ]; then c=$GREEN
    elif [ "$cache_rate" -ge 50 ]; then c=$YELLOW
    else                                  c=$DIM
    fi
    [ -n "$line2" ] && line2="${line2} ${DIM}|${RESET} "
    line2="${line2}${DIM}cache${RESET} ${c}${cache_rate}%${RESET}"
  fi
fi

# ── rate limits ───────────────────────────────────────────────────────────────
# Label shows time remaining until each window resets. `resets_at` is Unix
# epoch seconds (confirmed schema); fall back to the static window name when
# it's missing or already past.
now=$(date +%s)
rate=""
for triple in "5h:$five_hr_pct:$five_hr_reset" "7d:$seven_day_pct:$seven_day_reset"; do
  label="${triple%%:*}"
  rest="${triple#*:}"
  value="${rest%%:*}"
  reset_at="${rest#*:}"
  [ -z "$value" ] && continue
  p=$(printf '%.0f' "$value")
  if   [ "$p" -ge 85 ]; then c=$RED
  elif [ "$p" -ge 60 ]; then c=$YELLOW
  else                        c=$GREEN
  fi
  if [ -n "$reset_at" ] && [ "$reset_at" -gt "$now" ] 2>/dev/null; then
    label=$(fmt_time $(( (reset_at - now) / 60 )))
  fi
  [ -n "$rate" ] && rate="${rate} "
  rate="${rate}${DIM}${label}:${RESET}${c}${p}%${RESET}"
done
[ -n "$rate" ] && segments+=("$rate")

# ── join + emit (single %b pass, hard reset) ──────────────────────────────────
SEP=" ${DIM}|${RESET} "
result=""
for s in "${segments[@]}"; do
  if [ -z "$result" ]; then result="$s"
  else result="${result}${SEP}${s}"
  fi
done

printf '%b\033[0m\n' "$result"
[ -n "$line2" ] && printf '%b\033[0m\n' "$line2"
