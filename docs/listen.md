# Sending code to Plink from an editor

`plink --listen [port]` evaluates code that an editor sends over a local port, 6015 by default. It starts without the REPL (add `--repl` to have both), and the music keeps playing when an editor disconnects. Files named on the command line are played first, as usual.

## Security

The port runs any Ruby code it is sent, as you. So it is off unless you ask for it, it listens on 127.0.0.1 only, and every connection has to give a token before anything runs.

Plink makes a new token each time it starts and writes it to `~/.local/state/plink/listen-<port>.token` (under `$XDG_STATE_HOME` if that is set). Only you can read the file, and it is deleted when Plink stops. To choose the token yourself, set `PLINK_LISTEN_TOKEN`; it is still written to the file.

## Messages

One JSON object per line, in both directions. A request may carry an `id`, which its reply repeats.

A connection's first request must include `token`; later ones needn't. A wrong or missing token gets an error, and the connection is closed. A request with nothing to evaluate just checks the token:

```json
{"token": "9f2c..."}
{"ok": true, "version": "0.2.0"}
```

### Evaluating

```json
{"id": 1, "eval": "d1 s(\"bd sn\")", "source": "dilla.rb", "line": 6, "gen": 3}
{"id": 1, "ok": true, "slots": ["d1"], "value": "d1 ▶ #<Pattern ...>", "output": "", "gen": 3}
```

| request field | meaning |
|---|---|
| `eval` | the code |
| `source` | optional: a name for it, such as the file's path |
| `line` | optional: the 0-based line in `source` where the code starts |
| `gen` | optional: the evaluation's number, for [highlighting](highlighting.md). For now it is only repeated in the reply |

| reply field | meaning |
|---|---|
| `ok` | whether it ran without errors |
| `slots` | the slots it played. Empty for `hush`, `cps`, `once` and the like |
| `value` | the last value, as the REPL would show it (cut at 2000 characters), or `null` after an error |
| `output` | what the code printed, for example with `show` |
| `gen` | the request's `gen`, if it had one |
| `error` | only after an error: every message, one after the other |
| `errors` | only after an error: a list of `{"slot", "line", "message"}` |

`line` in `errors` is 0-based in `source`, or `null` if it isn't known. `slot` is `null` for an error outside a slot.

`d1` reports its own errors and the code after it still runs, so there can be several errors, and `slots` can list slots that did play. Any other error ends the evaluation. That includes a mistake in mini-notation, because `s("bd [")` fails before `d1` sees it.

Ebb's `eval_source` replies with the same `ok`, `slots`, `value`, `gen` and `error`. `output` and `errors` are Plink's own.

Evaluations run one at a time and share local variables. One that takes longer than 10 seconds is stopped with an error. `exit` doesn't stop Plink.

### Problems while playing

A pattern can fail long after its reply. Every connection that has given the token also gets these messages, in the same form as Ebb's pattern server sends them. They have no `id`, and may arrive between a request and its reply:

```json
{"event": "failed", "slot": "d1", "message": "RuntimeError: ...; back to its previous pattern"}
{"event": "stopped", "slot": "d1", "message": "..."}
{"event": "warning", "slot": null, "message": "unknown control :gian (did you mean :gain?)"}
{"event": "error", "slot": null, "message": "..."}
```

`slot` is `null` for a failed `once`. A log window can open its own connection, give the token and only read.
