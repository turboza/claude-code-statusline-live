# 02 — ANSI escape leakage corrupting the prompt above

## Symptom

After the statusline rendered, the prompt line and main panel started losing uppercase letters. `Adapt` → `|dapt`, `Ask` → `|sk`, diffs showed `appl_t`, `ever_twhere`, `Onl_t`. Always uppercase letters or specific ASCII characters that happen to be valid ANSI CSI terminators (A, B, C, D, S, T, H, J, K).

## Root cause

Double interpretation pass of `\033` sequences.

In the buggy version:
1. Color variables held **literal** `\033[Nm` strings (4 bytes: `\`, `0`, `3`, `3`).
2. Helper functions then passed those variables through `printf`'s **format string**:
   ```bash
   printf "${MAGENTA}%s${RESET}" "$x"
   ```
   `printf` interprets `\033` in the format string and emits real ESC (0x1B) bytes there. The result mixed real ESC bytes (from the format string) with literal `\033` strings (from variables interpolated as `%s`).
3. A final `printf "%b\n" "$result"` interpreted backslash escapes again — but only on the surviving literals — injecting **new** ESC bytes mid-stream.
4. An unterminated `\033[` then leaked into the terminal buffer.
5. The terminal's CSI parser consumed the **next character** (the next uppercase letter from the line above) as the sequence terminator. `\033[A` = cursor up, `\033[S` = scroll up. The letter got eaten and reinterpreted as a cursor command.

## The fix (three rules)

1. **Keep all color codes as literal `\033[Nm` strings everywhere.** Single-quoted: `MAGENTA='\033[35m'`. No pre-baked real ESC bytes anywhere.

2. **Never pass color variables through `printf`'s format string.** Build plain strings only:
   ```bash
   seg="${MAGENTA}${name}${RESET}"      # ✓ string concat
   printf "${MAGENTA}%s${RESET}" "$x"   # ✗ color in format string
   ```
   Format strings must be string literals with no `\033` (or no color variables interpolated).

3. **One final `printf '%b\033[0m\n' "$result"` at the very end.** That's the only place backslash escapes get interpreted. Ending with `\033[0m\n` guarantees a hard reset + newline so no half-finished CSI sequence can leak forward.

## CSI leakage signature

If the terminal starts eating uppercase letters from the line **above** the statusline (especially A, B, C, D, S, T, H, J, K), suspect an unterminated `\033[` in a recently changed script.

## Related

- DEC Special Graphics (`\033(0`) is a separate corruption class. Symptom there is `o` rendering as `↻` arrows in branch names — characters get *substituted*, not eaten. See learning 01 for the diagnostic table.
- GPU glyph atlas corruption looks like garbled text that becomes readable when highlighted. Different layer entirely (renderer, not script).
