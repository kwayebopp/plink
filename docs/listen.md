# Sending code to Plink from an editor

`plink --listen [port]` evaluates code that an editor sends over a local port, 6015 by default. It starts without the REPL (add `--repl` to have both), and the music keeps playing when an editor disconnects. Files named on the command line are played first, as usual.

## Security

The port runs any Ruby code it is sent, as you. So it is off unless you ask for it, it listens on 127.0.0.1 only, and every connection has to give a token before anything runs.

Plink makes a new token each time it starts and writes it to `~/.local/state/plink/listen-<port>.token` (under `$XDG_STATE_HOME` if that is set). Only you can read the file, and it is deleted when Plink stops. To choose the token yourself, set `PLINK_LISTEN_TOKEN`; it is still written to the file.

## Messages

[Ebb](https://github.com/kwayebopp/ebb) uses the same evaluation replies, highlights, notes and problem messages, so one editor client works with both. This page is the shared description, so change both projects together. How they connect differs: Ebb never runs code sent to its port, and its docs describe how to evaluate there.

One JSON object per line, in both directions. A request may carry an `id`, which its reply repeats.

A connection's first request must include `token`; later ones needn't. A wrong or missing token gets an error, and the connection is closed. A request with nothing to evaluate just checks the token:

```json
{"token": "9f2c..."}
{"ok": true, "version": "0.2.0"}
```

### Evaluating

```json
{"id": 1, "eval": "d1 s(\"bd sn\")", "source": "dilla.rb", "line": 6, "gen": 3}
{"id": 1, "ok": true, "slots": ["d1"], "value": "d1 ▶ #<Pattern ...>", "output": "", "gen": 3, "error": null, "errors": []}
```

| request field | meaning |
|---|---|
| `eval` | the code |
| `source` | optional: a name for it, such as the file's path |
| `line` | optional: the 0-based line in `source` where the code starts |
| `gen` | optional: the evaluation's number, for [highlights](#highlights). Use a new number for each evaluation |

| reply field | meaning |
|---|---|
| `ok` | whether it ran without errors |
| `slots` | the slots it played, including any before an error. Empty for `hush`, `cps`, `once` and the like |
| `value` | the last value, as the REPL would show it, or `null` after an error. At most 2000 characters |
| `output` | what the code printed, for example with `show`, or `""`. At most 10000 characters |
| `gen` | the request's `gen`, or `null` |
| `error` | `null`, or every error as one text to show |
| `errors` | `[]`, or a list of `{"slot", "line", "message"}` |

Every reply to an evaluation has all of these fields. When `value` or `output` is longer than its limit, the start is kept and `…` is added.

In `errors`:

- `line` is 0-based in `source`, like the request's. It is the best line known, which may be where the statement starts, or `null`.
- `slot` is `null` for an error outside a slot.
- `message` leaves out the position. `error` puts it first, as `source:line: message`, with a 1-based line for people to read. Don't take the line from there.

A rejected pattern is an error even when the slot's old pattern keeps playing. `source` is `"editor"` if the request has none.

`d1` reports its own errors and the code after it still runs, so there can be several errors, and `slots` can list slots that did play. Any other error ends the evaluation. That includes a mistake in mini-notation, because `s("bd [")` fails before `d1` sees it.

Evaluations run one at a time and share local variables. One that takes longer than 10 seconds is stopped with an error; the reply still lists what it played and printed. `exit` doesn't stop Plink.

### Highlights

An editor can ask to be told which words of mini-notation are sounding:

```json
{"op": "highlights", "on": true}
{"ok": true}
```

`"on": false`, or closing the connection, stops it. From then on, each event that plays sends that connection a message:

```json
{"event": "highlight", "slot": "d1", "ranges": [["dilla.rb", 3, 6, 6, 8]], "time": 1766431200.25, "dur": 0.5, "color": null}
```

| field | meaning |
|---|---|
| `slot` | the slot, or `null` for `once` |
| `ranges` | the words the event comes from, each as `[source, gen, line, from, to]`, without duplicates |
| `time` | when the sound starts, in Unix seconds, latency and `nudge` included. Messages come early (in Plink 0.2 to 0.3 seconds), so wait until then |
| `dur` | how long the event lasts, in seconds, after `clip` and `legato` |
| `color` | the event's `color` control, or `null` |

`line`, `from` and `to` are 0-based and count code points, and `to` is the column after the word. `source` and `gen` are those of the request that evaluated the string, so code evaluated without a `gen` sends no highlights. The code must start at the beginning of its `line`.

Words in `"..."`, `'...'` and `%(...)` count, over several lines too. Strings with escapes or interpolation, and strings changed by code, don't. Neither do heredocs in Plink, though Ebb gives positions inside them. An event with no such words sends nothing.

After `hush` or a new pattern, the highlights already sent for the next moment still stand, as do their sounds. A client that reads too slowly loses highlights first; replies and problems have more room in the queue. Ebb also closes a connection that stays blocked for a second, so be ready to reconnect. Plink playing on Ebb sends no highlights or notes yet.

### Notes

A piano roll or a similar display can ask for every event sent to SuperDirt, whether or not its source is known:

```json
{"op": "notes", "on": true}
{"ok": true}
{"event": "note", "slot": "d1", "time": 1766431200.25, "dur": 0.5, "color": null, "s": "superpiano", "n": 3, "note": null, "orbit": 0}
```

`slot`, `time`, `dur` and `color` mean the same as in highlights, and `"on": false` and slow clients work the same way. A connection can ask for both.

| field | meaning |
|---|---|
| `s` | the sound's name, or `null` |
| `n` | the `n` control, or `null` |
| `note` | the `note` control in semitones, where 0 is middle C, or `null` |
| `orbit` | the SuperDirt orbit it plays on: the pattern's own `orbit`, or else 0 to 11 for `d1` to `d12` and 0 for other slots. SuperDirt wraps numbers past its last orbit |

SuperDirt uses `n` as the pitch for its synths when there is no `note`, as in `n("0 3").s("superpiano")`. For samples `n` picks the sample. Plink can't tell which names are synths, so the client decides. Controls such as `octave` and `speed` also change the pitch and aren't included. A chord sends a message per note, and an event SuperDirt can't play sends none.

### Problems while playing

A pattern can fail long after its reply. Every connection that has given the token also gets these messages, in the same form as Ebb's pattern server sends them. They have no `id`, and may arrive between a request and its reply:

```json
{"event": "failed", "slot": "d1", "message": "RuntimeError: ...; back to its previous pattern"}
{"event": "stopped", "slot": "d1", "message": "..."}
{"event": "warning", "slot": null, "message": "unknown control :gian (did you mean :gain?)"}
{"event": "error", "slot": null, "message": "..."}
```

`slot` is `null` for a failed `once`. A log window can open its own connection, give the token and only read. Clients should show an `event` they don't know as plain text.
