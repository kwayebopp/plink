# Sending code to Plink from an editor

`plink --listen [port]` evaluates code that an editor sends over a local port, 6015 by default. It starts without the REPL (add `--repl` to have both), and the music keeps playing when an editor disconnects. Files named on the command line are played first, as usual.

## Security

The port runs any Ruby code it is sent, as you. So it is off unless you ask for it, it listens on 127.0.0.1 only, and every connection has to give a token before anything runs.

Plink makes a new token each time it starts and writes it to `~/.local/state/plink/listen-<port>.token` (under `$XDG_STATE_HOME` if that is set). Only you can read the file, and it is deleted when Plink stops. To choose the token yourself, set `PLINK_LISTEN_TOKEN`; it is still written to the file.

## Messages

[Ebb](https://github.com/kwayebopp/ebb) uses the same evaluation replies, highlights, notes, mixer and problem messages, so one editor client works with both. This page is the shared description, so change both projects together. How they connect differs: Ebb never runs code sent to its port, and its docs describe how to evaluate there.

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

### Mixer

Every slot has a strip of four settings, which change its events before SuperDirt gets them. They belong to the slot's name, so they can be set before it plays, and they stay when its pattern changes and through mute, solo, `hush` and `unhush`.

| setting | range | default | what it does to each event |
|---|---|---|---|
| `level` | 0 to 1.5 | 1 | multiplies `gain`. At 0 the event isn't sent, so there are no highlights or notes for it either |
| `filter` | -1 to 1 | 0 | below 0 takes away highs, above 0 takes away lows. Sets `djf` to `(filter + 1) / 2`, in place of the pattern's own. At 0 the pattern's own `djf` stays |
| `reverb` | 0 to 1 | 0 | adds to `room`, up to 1. `size` is 0.7 if the event has none |
| `delay` | 0 to 1 | 0 | adds to `delay`, up to 1. Without a `delaytime` the echoes are 3/16 of a cycle apart, and without a `delayfeedback` it is 0.5 |

To change a strip, send the settings to change. Numbers outside a range are moved to its end:

```json
{"op": "mix", "slot": "d1", "level": 0.8, "filter": -0.4}
{"ok": true}
```

Mute and solo take slots that have a pattern. `mute` and `unmute` also take `"all"`, and an empty list ends solo:

```json
{"op": "mute", "slot": "d1"}
{"op": "unmute", "slot": "all"}
{"op": "solo", "slots": ["d1", "d2"]}
```

To draw a mixer, ask for its state:

```json
{"op": "mix", "on": true}
{"ok": true}
{"event": "mix", "slots": [{"slot": "d1", "muted": false, "solo": false, "level": 0.8, "filter": -0.4, "reverb": 0, "delay": 0}]}
```

The event comes once after the reply, then after each change, whoever made it: a strip, mute, solo, or a slot that starts or stops. It always lists every slot that has a pattern, muted ones too, but not `once`: `d1`, `d2` and so on, then the other names. A client that reads slowly skips states, but always gets the last one. `"on": false` stops it.

Things to know:

- A change is heard from the next events on, up to 0.3 seconds later in Plink. Notes that already sound don't change.
- Reverb and delay belong to an orbit in SuperDirt. Slots that share one, by setting `orbit` or as `d13` to `d16` do, change each other's sends: the last event's settings count for all of them.
- SuperDirt's `djf` always has a filter at 10 kHz or below when it is on, so moving `filter` from 0 dulls the sound a little, in both directions. It needs SuperCollider's sc3-plugins.
- `once` has no strip. Plink playing on Ebb passes `mix`, `mute` and `solo` on, but sends no `mix` events.

### Problems while playing

A pattern can fail long after its reply. Every connection that has given the token also gets these messages, in the same form as Ebb's pattern server sends them. They have no `id`, and may arrive between a request and its reply:

```json
{"event": "failed", "slot": "d1", "message": "RuntimeError: ...; back to its previous pattern"}
{"event": "stopped", "slot": "d1", "message": "..."}
{"event": "warning", "slot": null, "message": "unknown control :gian (did you mean :gain?)"}
{"event": "error", "slot": null, "message": "..."}
```

`slot` is `null` for a failed `once`. A log window can open its own connection, give the token and only read. Clients should show an `event` they don't know as plain text.
