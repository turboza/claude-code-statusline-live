#!/usr/bin/env bash
# Stop hook: record the cost at the moment Claude finished responding.
#
# The statusline writes the live cost to a "lastcost" file on every render.
# Here we snapshot that into a "stopmarker" file. The statusline then:
#   - Freezes the per-prompt delta at its final value (while cost == marker)
#   - Auto-resets the baseline when cost grows past the marker (= new prompt
#     started, regardless of UserPromptSubmit / queue timing)
input=$(cat)
session_id=$(jq -r '.session_id // "default"' <<<"$input" 2>/dev/null)
lastcost_file="/tmp/claude-statusline-${session_id}-lastcost"
stop_marker="/tmp/claude-statusline-${session_id}-stopmarker"

if [ -f "$lastcost_file" ]; then
  cp "$lastcost_file" "$stop_marker"
else
  # Statusline hasn't rendered yet this session; leave empty,
  # statusline will fill it on next tick.
  : > "$stop_marker"
fi
exit 0
