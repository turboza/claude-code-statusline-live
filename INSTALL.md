# Install

## One-step (recommended)

Open Claude Code and paste:

```
Set up cc-statusline-live from https://github.com/<owner>/cc-statusline-live
```

Claude reads this repo (the [README](README.md) lists default + optional components, [CLAUDE.md](CLAUDE.md) has the setup workflow and ANSI safety rules), copies the scripts to `~/.claude/`, merges `settings.json`, and tells you what it did.

After install, just keep talking to Claude — *"add the burn-rate widget"*, *"swap the rate limit colors"*. It'll discover what's available from CLAUDE.md and edit the right files.

## Manual

```bash
git clone https://github.com/<owner>/cc-statusline-live ~/code/cc-statusline-live
cp ~/code/cc-statusline-live/bin/*.sh ~/.claude/
chmod +x ~/.claude/statusline-command.sh ~/.claude/clear-prompt-baseline.sh
```

Merge `settings.example.json` into `~/.claude/settings.json` (`statusLine` block + `UserPromptSubmit` hook).

## Verify

Start a new Claude Code session. Two-line statusline at the bottom. Send a prompt, watch `(+$X.XXXX)` tick up live.

## Uninstall

```bash
rm ~/.claude/statusline-command.sh ~/.claude/clear-prompt-baseline.sh
```

Remove the `statusLine` block and `UserPromptSubmit` hook from `~/.claude/settings.json`.
