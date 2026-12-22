# Live highlighting: a proposal for Plink and Ebb

Status: proposal. Only the evaluation port (part 4) is built, in Plink: see [listen.md](listen.md).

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

A position is `[source, gen, line, from, to]`:

- `source` is the name the code was evaluated under: a file path, or a name the plugin chose.
- `gen` says which evaluation the position belongs to (see part 3).
- `line` is 0-based, and `from` and `to` are 0-based columns on that line, counted in Unicode code points. A mini-notation word never spans lines, so one line is enough.

Code points avoid the byte-versus-UTF-16 difference between editors; each plugin converts to what its editor uses. Engines that count bytes internally convert before sending: in `"é bd"`, `bd` is at bytes 3–5 but code points 2–4.

Strings with escapes or interpolation get no positions in either engine, because their text in the file differs from their value.

**Plink.** Ruby includes Prism, its parser. When Plink evaluates code, it parses it with Prism and finds each string literal's line and column (`content_loc.start_line` and `start_character_column`, which counts code points; `start_column` counts bytes). It passes them to the mini-notation parser, which already takes an offset (`Mini.mini(src, offset:)`) and already counts code points. `%()` strings work like `"..."`.

**Ebb, for Elixir code.** In compiled code, a sigil's argument carries `[line:, column:]` metadata, where `column` is the 1-based column of the `~`; for `~m"..."` the text starts at 0-based column `column + 1`. Modifiers come after the string, so they don't shift it. Two caveats: a heredoc `~m"""` gives the opening line and the text starts on the next one, and code run through `Code.eval_string` (so IEx too) has lines but no columns. Ebb's own evaluation path therefore parses with `Code.string_to_quoted!(code, columns: true)` and runs the result with `Code.eval_quoted`.

**Ebb, for server clients.** A string in a call tree may carry its position:

```json
["s", {"mini": "bd [sn cp]", "loc": ["dilla.rb", 6, 7]}]
```

`loc` is the source name, the line, and the column where the string's text starts. The `gen` is given once per request rather than per string:

```json
{"op": "play", "slot": "d1", "pattern": ..., "gen": 3}
```

Ebb adds `loc` to the word positions as it builds the pattern. A plain string still works and gets no highlighting. This is how Plink playing on Ebb would be highlighted.

### 2. Highlight messages

When an engine sends an event to SuperDirt, it also sends a highlight message for it. Both engines already work ahead of time, so the message arrives before the sound.

```json
{"slot": "d1",
 "ranges": [["dilla.rb", 3, 6, 8, 10], ["lib/kit.rb", 1, 2, 15, 16]],
 "time": 1766431200.25, "dur": 0.17, "color": null}
```

| field | meaning |
|---|---|
| `slot` | the slot playing the event |
| `ranges` | every `[source, gen, line, from, to]` in the event's locations |
| `time` | when the sound starts, as Unix time in seconds, latency included |
| `dur` | how long to show the outline, in seconds |
| `color` | the event's `color` control, or `null` |

Each range names its own source, because one event can combine strings from different files: a pattern defined in one file and played from another, or two editor buffers.

`time` is wall-clock time, so the editor needs no shared clock. Both engines run on monotonic clocks, so they convert to Unix time when the packet is sent, not when the event is computed. A scheduler that skips events after a stall then can't send stale highlights. Messages go as JSON, one per UDP datagram, to `127.0.0.1:6014` by default. Nothing is sent unless something asked for highlights, so a performance without an editor plugin pays nothing. Events without positions send nothing.

The rate is low: eight hi-hats a cycle in four slots at 0.5 cps is 16 messages a second.

### 3. The editor plugin

One plugin per editor, the same for both engines. It:

1. sends the code to the engine itself (part 4), naming the source and a new `gen` number. The engine replies with the slots that evaluation played;
2. at that moment, puts an invisible mark on every string in the evaluated text, so later edits move the marks with the text, and stores the marks under that `gen`;
3. on each message, outlines the ranges it names, using the marks of the range's `gen`, from `time` for `dur` seconds, in `color` if given;
4. drops a `gen`'s marks only once every slot it played has been played again by a later evaluation.

Rule 4 matters when only part of a file is re-evaluated. If `d1` and `d2` were played from one file in gen 3 and the user then re-evaluates only `d1` (gen 4), `d2` keeps playing from gen 3, and its gen-3 marks still point at the right text.

Because the plugin does the evaluating, it always knows which text the positions refer to, even after the user edits the buffer.

### 4. An evaluation port

To let a plugin evaluate code, each engine accepts it over a local socket.

An evaluation port runs any code it is sent, so it is off unless asked for, listens only on loopback, and takes a token like Ebb's `server_token`.

- **Plink:** `plink --listen [port]` reads JSON requests such as `{"eval": "d1 s(\"bd sn\")", "source": "dilla.rb", "line": 6, "gen": 3, "token": "..."}`. It evaluates the code as the REPL would and replies with the slots played and any errors. Failures on a later cycle are pushed on the open connection. This much is built, and [listen.md](listen.md) describes it. Still to come: offsetting word positions by `line`, and using `gen`. When Plink plays on Ebb, the same request sends trees with `loc` positions and the `gen`.
- **Ebb:** the pattern server never evaluates code strings, and gets no `eval` op. For Elixir code, Ebb adds a function such as `Ebb.Live.eval_source(code, source, line, gen)`, which parses with columns, sets the source and gen for the patterns it plays, and evaluates. A plugin calls it through the user's own node (`iex --sname` and a remote shell or `:rpc`, which Erlang's cookie authenticates), not through the pattern server.

## Order of work

1. Plink: the `--listen` evaluation port. Done.
2. Plink: Prism positions for evaluated code, and highlight messages from the local scheduler. Test them with a tiny UDP listener that prints what it gets.
3. A first editor plugin. It shouldn't assume modal editing.
4. Ebb: `{"mini", "loc"}` strings and a request `gen` in trees, and highlight messages from Ebb's scheduler. Plink then sends `loc` and `gen` when playing on Ebb.
5. Ebb: positions for Elixir code through `~m` and `Ebb.Live.eval_source`.

## Open questions

- Which editor first: VS Code, Neovim or Zed?
- Port 6014 looks free: Ebb binds UDP 6010 and TCP 6013, Tidal's listener uses 6011 and 6012, and SuperCollider uses 57110 and 57120. The plugin binds 6014; the engines only send to it.
- Whether highlighting is on by default once a plugin asks for it, or needs a flag.
- Positions for strings Plink builds itself, such as the patterns `arp` makes from chord names: events from them keep the chord's position, which is probably what people want.
