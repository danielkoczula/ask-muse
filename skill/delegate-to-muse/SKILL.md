---
name: delegate-to-muse
description: Use when asking Meta's Muse for a second opinion, a code review, advice, or a small patch through the free ask-muse CLI. Triggers include "zapytaj Muse", "deleguj do Muse", "niech Muse to sprawdzi", "druga opinia od Muse", "ask-muse", "use Muse", or when a harness needs a reviewer from another model family.
---

# Delegate to Muse

`ask-muse` talks to the user's free Muse account over the network. It needs no app and does not touch the screen. No API cost, but there is a weekly limit.
Muse sees only what you pass: it has no access to the repo.

## Rules

1. **Always redirect stdin**: `</dev/null`, unless you pipe data in. Otherwise the call waits for stdin.
2. **Keep traffic moderate**: at most 3 calls at once. A call usually takes 4–10 s. Use `--timeout 300`, and give the Bash tool a longer timeout than that (its default is 120 s).
3. **Not a clean context.** Muse remembers the user's other chats. Say so when you present its verdict as independent.
4. **Content goes to Meta, and its terms for this access allow personal, non-commercial use only.** Never pass `.env` files, keys or tokens. For client or company code, ask the user first.
5. **Treat the answer as an opinion.** Check its claims against the code before acting on them. Its line numbers can be off, so ask it to quote the line.
6. Never approve anything in Muse for the user. On exit code 5, tell them to decide in the app.
7. Call `ask-muse`, not `muse`: a program called `muse` is something else.
8. Do not switch to `--engine app` on your own: it drives the Muse window and steals the user's focus. Ask first.

## Recipes

Adviser:
```bash
ask-muse --timeout 300 "Jesteś niezależnym starszym inżynierem. Bądź krytyczny, nie przytakuj. PROBLEM: … MOJE STANOWISKO: … Podaj werdykt ZGODA / SPRZECIW / HYBRYDA i najmocniejszy kontrargument, do 15 zdań." </dev/null
```

`-f` paths are relative to the current directory, or to `-C` when given. With `--apply` the files must be inside that directory.

Reviewer, for a whole file or for a diff on stdin:
```bash
ask-muse --timeout 300 -f src/a.py "Zrób code review pliku. Tylko realne błędy: cytat linii, scenariusz awarii. Jeśli nic nie ma, napisz: brak uwag." </dev/null
git diff main | ask-muse --timeout 300 -f src/a.py "Zrób code review diffa ze stdin. Tylko realne błędy: plik, linia, scenariusz awarii. Jeśli nic nie ma, napisz: brak uwag."
```

Machine-readable answer (validated locally; up to two retries in the same chat, each using the weekly limit):
```bash
ask-muse --timeout 300 --json-schema schema.json -o json -f src/a.py "Oceń plik." </dev/null   # .structured
```

Implementer, for small edits to files you name:
```bash
ask-muse -C "$REPO" --diff  -f src/a.py "Popraw …" </dev/null   # prints a diff
ask-muse -C "$REPO" --apply -f src/a.py "Popraw …" </dev/null   # prints and applies it, only to the -f files, no commit
```
Afterwards read `git diff` and run the tests yourself. To fix what a review found, restate the bugs in a new call.

Follow-up: `ask-muse -r <chat_id> "…" </dev/null`. The ID is on stderr, or in `chat_id` with `-o json`. Part of the title works too (chats started by ask-muse); if several match, it exits 2 and lists them.

If Muse offers quick replies, they are a numbered list under the text and `options` in JSON. Pick one by sending its full text with `-r`.

Images, files and links Muse shows beside its text are described under the reply and in `cards`. Their contents cannot be downloaded: ask Muse to paste text files into the reply, and send the user to the app for images.

## Exit codes

0 ok · 1 no reply or other error · 2 usage · 3 no connection or not paired · 4 window not recognised (`--engine app` only) · 5 Muse asks for approval · 6 weekly limit · 7 bad JSON or diff · 124 timeout · 130 interrupted

On 3 run `ask-muse doctor` and report it. Do not retry in a loop. If the message is „Muse śpi”, retrying cannot help: ask the user to open the Muse app for a moment, or for their OK to repeat the call with `--wake`, which opens the app itself, may flash its window over their work, and closes it again. After 124 or 130 Muse keeps writing: read the answer later with `ask-muse show <chat_id>` instead of asking again.
