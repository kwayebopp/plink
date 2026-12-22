# Live highlighting: a proposal for Plink and Ebb

Status: proposal. Nothing here is built yet.

While a pattern plays, Strudel outlines each word of mini-notation at the moment it sounds. This proposal brings the same thing to Plink and Ebb. It uses one message format that both engines send, so one editor plugin works with either, and with any other client of Ebb's pattern server.

## How Strudel does it

Strudel's editor runs in the browser, so it can do everything in one place:

1. Before evaluating, its transpiler parses the code and rewrites each string so the string knows its position in the document. Mini-notation adds that position to the position of each word inside the string.
2. Every event carries `context.locations`, a list of `{start, end}` ranges. Combining patterns merges the lists, so an event from `s("bd").n("<0 1>")` points at both `bd` and `0`.
3. After evaluating, the editor puts an invisible mark on every word range. CodeMirror moves the marks as the text is edited.
4. On every animation frame, the editor asks the scheduler for the events sounding now and outlines the marks they point at, in the event's `color` if it has one.

Sources: `packages/transpiler/transpiler.mjs`, `packages/codemirror/highlight.mjs` and `packages/codemirror/codemirror.mjs` in Strudel.

Plink and Ebb already do step 2: their mini-notation parsers record each word's position inside its string, and the positions survive combining. What they lack is the position of the string in the file, a way to tell an editor what is sounding, and an editor that listens.

## The parts

### 1. Positions in the source

A position is `[line, from, to]`: a 0-based line, and 0-based start and end columns on that line, counted in Unicode code points. A mini-notation word never spans lines, so one line is enough. Code points avoid the byte-versus-UTF-16 difference between editors; each plugin converts to what its editor uses.

**Plink.** Ruby includes Prism, its parser. When Plink evaluates code, it parses it with Prism and finds each string literal's line and column. It then passes them to the mini-notation parser, which already takes an offset (`Mini.mini(src, offset:)`). Strings with escapes or interpolation get no positions, because their text in the file differs from their value. `%()` strings work like `"..."`.

**Ebb, for Elixir code.** The `~m` sigil gets its caller's line from `__CALLER__`, and its column where the compiler provides one.

**Ebb, for server clients.** A string in a call tree may carry its position:

```json
["s", {"mini": "bd [sn cp]", "at": ["dilla.rb", 6, 7]}]
```

`at` is the source name, the line, and the column where the string's text starts. Ebb adds it to the word positions as it builds the pattern. A plain string still works and gets no highlighting. This is how Plink playing on Ebb would be highlighted.

### 2. Highlight messages

When an engine sends an event to SuperDirt, it also sends a highlight message for it. Both engines already work ahead of time, so the message arrives before the sound.

```json
{"source": "dilla.rb", "gen": 3, "slot": "d1",
 "ranges": [[6, 8, 10], [7, 15, 16]],
 "at": 1766431200.25, "dur": 0.17, "color": null}
```

| field | meaning |
|---|---|
| `source` | the name the code was evaluated under: a file path, or a name the plugin chose |
| `gen` | which evaluation of that source the positions belong to (see part 3) |
| `slot` | the slot playing the event |
| `ranges` | every `[line, from, to]` in the event's locations |
| `at` | when the sound starts, as Unix time in seconds, latency included |
| `dur` | how long to show the outline, in seconds |
| `color` | the event's `color` control, or `null` |

`at` is wall-clock time, so the editor needs no shared clock. Messages go as JSON, one per UDP datagram, to `127.0.0.1:6014` by default. Nothing is sent unless something asked for highlights, so a performance without an editor plugin pays nothing. Events without positions send nothing.

The rate is low: eight hi-hats a cycle in four slots at 0.5 cps is 16 messages a second.

### 3. The editor plugin

One plugin per editor, the same for both engines. It:

1. sends the code to the engine itself (part 4), naming the source and a new `gen` number;
2. at that moment, puts an invisible mark on every string in the evaluated text, so later edits move the marks with the text;
3. on each message with the current `gen`, outlines the marked ranges from `at` for `dur` seconds, in `color` if given;
4. ignores messages with an older `gen`, whose positions no longer match.

Because the plugin does the evaluating, it always knows which text the positions refer to, even after the user edits the buffer.

### 4. An evaluation port

To let a plugin evaluate code, each engine accepts it over a local socket.

- **Plink:** `plink --listen [port]` reads JSON requests such as `{"eval": "d1 s(\"bd sn\")", "source": "dilla.rb", "line": 6, "gen": 3}`. It evaluates the code as the REPL would, offsetting positions by `line`, and replies with `{"ok": true}` or the error. When Plink plays on Ebb, the same request sends trees with `at` positions.
- **Ebb:** the pattern server already takes trees. Elixir code would need a similar `eval` request, or a plugin could keep using Ebb's existing Elixir integration.

## Order of work

1. Plink: Prism positions for evaluated code, and highlight messages from the local scheduler. Test them with a tiny UDP listener that prints what it gets.
2. Plink: the `--listen` evaluation port.
3. A first editor plugin.
4. Ebb: `{"mini", "at"}` strings in trees, and highlight messages from Ebb's scheduler. Plink then sends `at` when playing on Ebb.
5. Ebb: positions for Elixir code through `~m`.

## Open questions

- Which editor first: VS Code, Neovim or Zed?
- Whether 6014 is free in practice. Ebb's pattern server uses 6013 and Tidal's control port is 6010.
- Whether highlighting is on by default once a plugin asks for it, or needs a flag.
- Positions for strings Plink builds itself, such as the patterns `arp` makes from chord names: events from them keep the chord's position, which is probably what people want.
