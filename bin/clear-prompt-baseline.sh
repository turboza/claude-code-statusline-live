#!/usr/bin/env bash
# UserPromptSubmit hook: clear the per-prompt cost baseline so the
# statusline starts a fresh meter on the next render.
session_id=$(jq -r '.session_id // "default"' 2>/dev/null)
rm -f "/tmp/claude-statusline-${session_id}-promptbaseline"
exit 0
