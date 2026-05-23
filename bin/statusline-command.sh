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
effort=$(jq_get '.effort.level')
thinking=$(jq_get '.thinking.enabled')
cost=$(jq_get '.cost.total_cost_usd')
lines_added=$(jq_get '.cost.total_lines_added')
lines_removed=$(jq_get '.cost.total_lines_removed')
session_id=$(jq_get '.session_id')

segments=()

# ── model (magenta) ───────────────────────────────────────────────────────────
if [ -n "$model" ]; then
  seg="${MAGENTA}${model}${RESET}"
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
  seg="${DIM}\$${RESET}${cost_fmt}"

  # per-prompt cost: baseline is reset by UserPromptSubmit hook
  # (~/.claude/clear-prompt-baseline.sh deletes this file on each prompt).
  # First statusline call after a prompt writes current cost as baseline;
  # subsequent calls show delta — live-accumulating while Claude works.
  baseline_file="/tmp/claude-statusline-${session_id:-default}-promptbaseline"
  if [ ! -f "$baseline_file" ]; then
    printf '%s' "$cost" > "$baseline_file"
  fi
  baseline=$(cat "$baseline_file" 2>/dev/null || echo "$cost")
  delta=$(awk "BEGIN { d = $cost - $baseline; printf \"%.4f\", (d > 0 ? d : 0) }")
  delta_nonzero=$(awk "BEGIN { print ($delta > 0.0001 ? 1 : 0) }")
  if [ "$delta_nonzero" = "1" ]; then
    seg="${seg} ${DIM}(+\$${RESET}$(printf '%.4f' "$delta")${DIM})${RESET}"
  fi

  segments+=("$seg")

  # cost-per-line (for line 2)
  total_lines=$(( ${lines_added:-0} + ${lines_removed:-0} ))
  if [ "$total_lines" -gt 0 ]; then
    cpl=$(awk "BEGIN { printf \"%.3f\", $cost / $total_lines }")
    cpl_seg="${DIM}\$${RESET}${cpl}${DIM}/ln${RESET}"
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

# ── rate limits ───────────────────────────────────────────────────────────────
rate=""
for pair in "5h:$five_hr_pct" "7d:$seven_day_pct"; do
  label="${pair%%:*}"
  value="${pair#*:}"
  [ -z "$value" ] && continue
  p=$(printf '%.0f' "$value")
  if   [ "$p" -ge 85 ]; then c=$RED
  elif [ "$p" -ge 60 ]; then c=$YELLOW
  else                        c=$GREEN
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
