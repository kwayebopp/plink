# Plink

Live-code algorithmic music patterns in Ruby.

Plink is a Ruby port of the [TidalCycles](https://codeberg.org/uzu/tidal) pattern language, closely following [Strudel](https://codeberg.org/uzu/strudel), Tidal's JavaScript port. It includes:

- the pattern engine
- mini-notation
- a native clock
- OSC output to [SuperDirt](https://github.com/musikinformatik/SuperDirt)

It has no runtime dependencies beyond Ruby itself. Plink was called Cyclone up to version 0.1.0.

```ruby
d1 s "bd*2 [sn cp] <hh*4 hh*8>"
d2 n("0 .. 7").scale("<c:minor e:dorian>").s("superpiano").off(1/8r) { it + 12 }
d3 s: "hh(5,8,<0 2>)", gain: sine.range(0.6, 1).slow(4)
hush
```

## Install

Plink needs Ruby 4.0 or later. Build Ruby with YJIT for the fastest scheduling; `exe/plink` turns YJIT on at startup. With [asdf](https://asdf-vm.com):

```bash
RUBY_CONFIGURE_OPTS="--enable-yjit" asdf install ruby 4.0.10
git clone https://github.com/kwayebopp/plink && cd plink
bundle install
```

You also need [SuperCollider](https://supercollider.github.io) with the SuperDirt quark installed (`Quarks.install("SuperDirt")`). Plink starts it for you; see below.

## Play

```bash
exe/plink                     # REPL
exe/plink --watch song.rb     # evaluate song.rb on every save; live-code from any editor
exe/plink --cps 0.6 --port 57120 --host 127.0.0.1
exe/plink --latency 0.3       # send events further ahead if SuperCollider prints "late"
exe/plink --no-boot           # don't start SuperCollider; use a SuperDirt you run yourself
exe/plink --watch --no-repl song.rb   # no REPL: just play the file, Ctrl-C to stop
exe/plink --boot-timeout 180  # wait longer for SuperDirt (large sample libraries)
```

`exe/plink --help` lists every option.

On start, `exe/plink` checks for SuperDirt on the port (it sends `/dirt/hello`):

- **SuperDirt is running:** Plink uses it and leaves it running when you quit.
- **SuperDirt isn't running:** Plink starts `sclang`. It waits until SuperDirt is listening and `scsynth` has loaded every sample (`/sync`). It stops `sclang` and `scsynth` again on exit (`q`, Ctrl-D, or SIGTERM).
  - If your `startup.scd` already starts SuperDirt, it is used as is, so your audio device and sample settings apply.
  - Otherwise Plink starts SuperDirt with default settings.
- **Something else holds the port** (often a leftover `scsynth`): Plink says which process, and starts without sound.

`sclang` is looked up in `$SCLANG`, then on `PATH`, then in `/Applications/SuperCollider.app`. Its output goes to `$TMPDIR/plink-superdirt.log`. SuperCollider is stopped even if Plink is killed with `kill -9` or crashes. A small guard script runs `sclang`, and it stops SuperCollider as soon as Plink's end of a pipe closes.

In the REPL:

| command | does |
|---|---|
| `d1 pattern` … `d16 pattern` | play `pattern` in a slot; `d1` alone returns the current pattern |
| `d1 s: "bd*2", n: "0 1"` | keyword form: one key per control, with structure from the first key |
| `d(:bass, pattern)` | a slot with any name |
| `hush` | stop everything |
| `unhush` | bring back what `hush` stopped (slots played since keep their new pattern) |
| `mute :d1`, `unmute :d1`, `solo :d2`, `unsolo` | mix |
| `mix :d1, level: 0.8, filter: -0.4, reverb: 0.3, delay: 0.2` | a mixer strip: how loud the slot is, a filter and effect sends, whatever it plays. `mix :d1` shows it, `mix :d1, reset: true` clears it |
| `cps 0.6`, `bpm 140` (4 beats per cycle), `cps` | set or get the tempo |
| `once s("cp*4")` | play one cycle, once |
| `show pattern, 2` | print the events of the first 2 cycles |
| `fn(:wob) { \|p\| p.lpf(sine.range(300, 3000).slow(4)) }` | define a new function: `.wob`, `wob` |
| `q` | quit |

If a pattern has an error, Plink prints it on one line and **the previous pattern keeps playing**. This covers mini-notation typos, which come with a caret pointing at the problem, and errors raised when the pattern is first queried. If a pattern passes that check but fails on a later cycle, only its slot changes: it goes back to its previous pattern for the same cycle, so there's no gap, and Plink logs `d1 failed: …; back to its previous pattern`. Each slot remembers its last 8 patterns. A slot with no earlier pattern stops. `hush` clears the history, and `unhush` brings it back along with the slots.

A pattern whose first cycle takes longer than a second to compute is refused too, with `took longer than 1000 ms to compute cycle 0; is the pattern too heavy?`, so a pattern that hangs can't freeze the REPL.

Plink also rejects two mistakes Ruby itself wouldn't catch, which would otherwise play wrong or silently. Like any other error, the line is refused and the previous pattern keeps playing:

```
d1: ArgumentError: s(...) got a control map {value: "hh", gain: 0.8} instead of sound names; check the parentheses, e.g. s("...").gain(0.8)
d1: ArgumentError: fast("x"): expected a number
```

The second check covers `fast`, `slow`, `hurry` and `ply`. If a bad value only shows up in a later cycle, as in `fast("<1 x>")`, the slot goes back to its previous pattern when that cycle plays.

A misspelled control name only gets a warning, and only when it is close to a known one. Custom synth parameters therefore still work:

```
plink: warning: unknown control :gian (did you mean :gain?)
```

## Writing patterns

**Strings are mini-notation, everywhere.** Anywhere a pattern is expected, you can also pass a number, an array (a sequence), or a range (`0..7`).

```ruby
s "bd*2 [sn cp]"
s("bd").fast("<1 2 4>")          # patterned arguments
n(0..7)                          # same as n("0 1 2 3 4 5 6 7")
s %(bd [sn cp])                  # %() strings need no quote escaping
```

**Chain methods.** Each transformation and control is a method:

```ruby
s("bd*4").n("0 .. 3").room(0.3).lpf(sine.range(200, 2000).slow(8))
```

**Pass functions** as a block, a symbol, a curried function, or a composition:

```ruby
s("bd sn").every(3) { it.fast(2) }
s("bd sn").every 3, :rev
s("bd sn").every 3, fast(2)
s("bd sn").every 3, fast(2) >> rev
s("bd sn").sometimes { it.speed(2) }
```

**Operators.** Structure always comes from the left:

| operator | meaning |
|---|---|
| `a + b`, `a - b`, `a * b`, `a / b`, `a % b`, `a ** b` | arithmetic on values, or on matching control keys; a plain number transposes `note`/`n` (`n("0 4") + 12`) |
| `a >> b` | merge controls from `b` into `a` (Tidal's `#`) |
| `a << b` | values from `a`, structure from `b` (Tidal's `<\|`) |
| `a \| b` | stack |
| `a.add.out(b)`, `.mix`, `.squeeze`, `.reset`, `.restart`, `.poly` | pick the structure (Strudel alignments) |

**Strings get pattern methods** in the REPL, wherever String doesn't already define a method of that name:

```ruby
d1 "bd*2 sn".s.room(0.3)
d1 "0 2 4".scale(:minor).n.s("superpiano")
~"bd sn"            # the parsed pattern
```

### Mini-notation

| syntax | meaning |
|---|---|
| `a b c` | sequence, squeezed into one cycle |
| `[a b] c` | sub-sequence |
| `<a b c>` | one per cycle |
| `a, b` · `[a, b]` | stack |
| `{a b, c d e}` · `{…}%4` | polymeter (steps per cycle) |
| `a*2` · `a/2` | faster · slower (patternable: `a*<2 3>`) |
| `a!3` · `a ! !` | replicate |
| `a@3` · `a _ _` | elongate |
| `a?` · `a?0.3` | randomly drop |
| `a \| b` | random choice per cycle |
| `a . b c` | feet: `a [b c]` |
| `a(3,8)` · `a(3,8,2)` · `a(<3 5>,8)` | euclidean rhythm |
| `bd:3` | sample number (lists) |
| `0 .. 7` | range |
| `~` · `-` | rest |
| `^[a b] c` | where the step count comes from (stepwise functions) |
| `c'maj` · `e4'min7'ii` | chords (with `n`/`note`) |

### Functions

- **Time:** `fast slow hurry early late rev revv palindrome iter iter_back ply ply_with linger rot rolled rolled_by zoom compress focus inside outside ribbon repeat_cycles swing swing_by press segment/seg`
- **Conditional:** `every first_of last_of when within within_ within_split chunk chunk_back fast_chunk sometimes often rarely almost_never almost_always some_cycles/somecycles never always fix unfix contrast sew stitch`
- **Structure:** `struct mask euclid euclid_rot euclid_off/eoff euclid_full euclid_legato off superimpose echo stut echo_with ghost ghost_by ghost_with layer stack fastcat/seq slowcat/cat timecat/stepcat arrange polymeter/pm brak bite`
- **Stepwise:** `pace take drop expand contract extend replicate stepalt stepearly steplate stack_left stack_right stack_center`
- **Random:** `rand irand perlin choose wchoose randcat/cycle_choose degrade degrade_by shuffle scramble seed`
- **Signals:** `sine cosine saw isaw tri square` (bipolar versions end in `2`), `range range2 rangex run quantise qfloor qceil`
- **Samples:** `jux jux_by chop striate slice splice loop_at fit chew`
- **Notes:** `n note scale` (`:minor`, `"e:dorian"`, …), note names (`c a5 eb4 cs`), chords (`c'maj e4'min7`), `mirror`/`flip` (melodic inversion around a note: `n("0 4 7").mirror("g")`; `-pat` is `mirror(0)`)
  - Chord modifiers apply left to right: `c'maj'i` (inversion, `'ii` for the second), `'o` (open: root an octave down), `'5` (play five notes), `'d2` (drop 2: the second note from the top moves down an octave), `'no5` (leave out the 5th; `'no1` gives a rootless chord)
- **Controls:** every SuperDirt parameter (`s n speed gain pan room size cutoff hcutoff vowel orbit begin end legato …`), plus Strudel aliases (`lpf hpf lpq bpf sz dt dfb att rel …`). They work as methods (`.room(0.3)`), as top-level functions (`room "0 0.3"`), and as keys (`ctrl(s: "bd", room: 0.3)`).
- **Orbits:** `d1` to `d12` each play on their own SuperDirt orbit, as in Tidal, so reverb and delay settings in one slot don't affect another. `cut` groups then work within a slot only. To share effects or a `cut` group, give the slots the same orbit, e.g. `.orbit(0)`.

`fix`, `unfix` and `contrast` take the controls to match first, then the function or functions, so a block fits: `s("bd sn").fix(s: "sn") { it.speed(2) }`. Tidal puts the function first. `sew` and `stitch` take Tidal's order as top-level functions (`sew("1 0", a, b)`); as methods, `a.sew("1 0", b)` plays `a` where the pattern is true. `euclid_off` rotates left like Tidal's `euclidOff`, while `euclid_rot` follows Strudel and rotates right.

`Plink.registry` lists every registered function with its aliases. Each also has a raw `_name` variant whose arguments are not patterned (for example, `_fast(2)`).

### Use as a library

```ruby
require "plink"
include Plink::DSL

pat = s("bd*2 [sn cp]").every(3) { it.rev }
pat.sort_haps_by_part.first_cycle.each { puts it }
# [ 0 → 1/4 | s:"cp" ]
# [ 1/4 → 1/2 | s:"sn" ]
# [ 1/2 → 3/4 | s:"bd" ]
# [ 3/4 → 1 | s:"bd" ]
pat.query_span(0, 4)               # the Haps of cycles 0 to 4
```

Patterns are immutable functions of time; querying is pure. `Plink::Scheduler` and `Plink::SuperDirt` are separate. An output is anything that responds to `#call(event)`, and a clock is anything that responds to `now`/`cycle_at`/`time_at`/`cps=`. You can plug in MIDI or Ableton Link that way.

### Sending code from an editor

`plink --listen` runs without the REPL and evaluates code that an editor sends to a local port. Replies carry the result and any errors, and failures on a later cycle are pushed as they happen. An editor can also ask which words of mini-notation are sounding, to highlight them. It needs a token, which Plink writes to a file only you can read. [docs/listen.md](docs/listen.md) describes the messages.

### Playing on Ebb

[Ebb](https://github.com/kwayebopp/ebb), the Elixir port, runs a pattern server. Plink can send its patterns there and let Ebb's clock play them:

```sh
plink --ebb                 # 127.0.0.1:6013; or --ebb host:port --ebb-token T
```

Or, from a running REPL, `connect "127.0.0.1:6013"`. `d1`, `once`, `hush`, `unhush`, `mute`, `solo` and `cps` then go to Ebb. Errors come back in one line, and the slot keeps its old pattern, as it does locally.

A pattern goes over as a tree of calls (`pat.to_tree`), so it can only use functions Ebb has, and a block passed to a function must make one call on its pattern (`every(3) { it.rev }`, not `{ it.rev.fast(2) }`). `fmap` and plain Ruby blocks can't be sent.

## Differences from Tidal and Strudel

- Names are snake_case (`degrade_by`, `jux_by`), with camelCase aliases where Strudel spells them that way.
- `within` follows Tidal: the function gets the whole pattern and its result is cut to the window, end excluded. `within_` is Tidal's `within'` (the window is zoomed, changed and squeezed back), and `within_split` is Strudel's `within` (the window's events, end included, are picked out first and the function's result isn't cut back).
- Truthiness follows Tidal: `0`, `false` and `nil` count as false in `struct`, `mask`, `when` and friends.
- There is no Ableton Link yet; the clock is a native monotonic clock.
- Random numbers match Strudel's default ("legacy") generator, so `rand`, `?` and `|` give the same results as Strudel.

## Troubleshooting

- **No sound:** check that nothing else holds port 57120. Plink names the program if something does; a leftover `scsynth` is the usual one. Quit it and start Plink again. SuperCollider plays through your Mac's default output unless your `startup.scd` names a device (`s.options.outDevice`).
- **"late" in `$TMPDIR/plink-superdirt.log`:** SuperCollider got the event after its play time.
  - A few small ones: raise `--latency` (to 0.3, say).
  - Bursts of up to several seconds: SuperCollider itself is stalling, usually because the machine is short of memory or CPU. Samples paged out to swap are slow to read back. Quit large apps, or load fewer sample folders in `startup.scd`.
  - Plink stalling, after laptop sleep for example, doesn't cause a burst: it logs `clock fell behind by N s; skipped the missed events` and carries on from the current time.
- **"Buffer UGen: no buffer data":** a sample was played before it had loaded. Plink waits for loading to finish on its own, so this only happens with a SuperDirt you started yourself. Add `s.sync;` after `loadSoundFiles` in `startup.scd`.
- **Slow boot:** loading samples takes most of the time. On macOS, Spotlight indexing the sample folders while you play adds load. A folder whose name ends in `.noindex` is skipped by Spotlight, and a symlink at the old path keeps SuperDirt working.

## Development

```bash
bundle exec rake test
bundle exec rubocop
```

Most of the test suite is ported from Strudel's own tests (`packages/pattern`, `packages/mini`), so behaviour is checked against Strudel's expected output.

See [ROADMAP.md](ROADMAP.md) for ideas being considered, such as Sonic Pi-style live blocks, MIDI output and Ableton Link.

## AI use

Plink is a port of TidalCycles and Strudel, and its license follows theirs. Unlike them, it was written with substantial help from an AI coding assistant (Claude, by Anthropic), working under its author's direction. The assistant generated most of the code, tests and documentation. The author made the design decisions, chose what to build, and tested it with real SuperCollider. Many of the tests are ported from Strudel's own test suite, but read the code before relying on it. Versions up to 0.1.0 (as Cyclone) were written by hand; the rewrite since then was not.

The Tidal and Strudel communities follow a [post-AI humane policy](https://codeberg.org/uzu/strudel/src/branch/main/POLICY.md) and decline LLM-generated contributions. Plink is not an official Tidal or Strudel project. Please don't submit code from it to either project, and don't bring questions about Plink to their channels.

That policy also notes that LLM-generated code may have no copyright holder in many jurisdictions. Plink's AGPL-3.0-or-later license covers whatever parts of it are copyrightable.

## Credits and license

Plink ports the design and algorithms of **Strudel** (© Strudel contributors, AGPL-3.0-or-later) and **TidalCycles** (© Tidal contributors, GPL-3.0). Many thanks to Alex McLean and everyone in the Tidal and Strudel communities.

Plink is free software under the **GNU Affero General Public License v3.0 or later**; see [LICENSE](LICENSE).

Why AGPL rather than Tidal's GPL v3? Much of Plink is ported from Strudel, which is AGPL v3, so Plink has to be AGPL v3 too. GPL v3 and AGPL v3 are written to be combined (section 13 of each), so this also respects Tidal's license.
