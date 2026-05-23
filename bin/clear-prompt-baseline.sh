#!/usr/bin/env bash
# UserPromptSubmit hook: clear the cost baseline so the statusline
# starts a fresh per-prompt cost meter on the next render.
session_id=$(jq -r '.session_id // "default"' 2>/dev/null)
rm -f "/tmp/claude-statusline-${session_id}-promptbaseline"
exit 0
