# Cyclone

Live-code algorithmic music patterns in Ruby.

Cyclone is a Ruby port of the [TidalCycles](https://codeberg.org/uzu/tidal) pattern language, closely following [Strudel](https://codeberg.org/uzu/strudel), Tidal's JavaScript port. It includes:

- the pattern engine
- mini-notation
- a native clock
- OSC output to [SuperDirt](https://github.com/musikinformatik/SuperDirt)

It has no runtime dependencies beyond Ruby itself.

```ruby
d1 s "bd*2 [sn cp] <hh*4 hh*8>"
d2 n("0 .. 7").scale("<c:minor e:dorian>").s("superpiano").off(1/8r) { it + 12 }
d3 s: "hh(5,8,<0 2>)", gain: sine.range(0.6, 1).slow(4)
hush
```

## Install

Cyclone needs Ruby 4.0 or later. Build Ruby with YJIT for the fastest scheduling; `exe/cyclone` turns YJIT on at startup. With [asdf](https://asdf-vm.com):

```bash
RUBY_CONFIGURE_OPTS="--enable-yjit" asdf install ruby 4.0.10
git clone https://github.com/kwayebopp/cyclone && cd cyclone
bundle install
```

You also need [SuperCollider](https://supercollider.github.io) with the SuperDirt quark installed (`Quarks.install("SuperDirt")`). Cyclone starts it for you; see below.

## Play

```bash
exe/cyclone                     # REPL
exe/cyclone --watch song.rb     # evaluate song.rb on every save; live-code from any editor
exe/cyclone --cps 0.6 --port 57120 --host 127.0.0.1
exe/cyclone --latency 0.3       # send events further ahead if SuperCollider prints "late"
exe/cyclone --no-boot           # don't start SuperCollider; use a SuperDirt you run yourself
```

On start, `exe/cyclone` checks for SuperDirt on the port (it sends `/dirt/hello`):

- **SuperDirt is running:** Cyclone uses it and leaves it running when you quit.
- **SuperDirt isn't running:** Cyclone starts `sclang`. It waits until SuperDirt is listening and `scsynth` has loaded every sample (`/sync`). It stops `sclang` and `scsynth` again on exit (`q`, Ctrl-D, or SIGTERM).
  - If your `startup.scd` already starts SuperDirt, it is used as is, so your audio device and sample settings apply.
  - Otherwise Cyclone starts SuperDirt with default settings.
- **Something else holds the port** (often a leftover `scsynth`): Cyclone says which process, and starts without sound.

`sclang` is looked up in `$SCLANG`, then on `PATH`, then in `/Applications/SuperCollider.app`. Its output goes to `$TMPDIR/cyclone-superdirt.log`. SuperCollider is stopped even if Cyclone is killed with `kill -9` or crashes. A small guard script runs `sclang`, and it stops SuperCollider as soon as Cyclone's end of a pipe closes.

In the REPL:

| command | does |
|---|---|
| `d1 pattern` … `d16 pattern` | play `pattern` in a slot; `d1` alone returns the current pattern |
| `d1 s: "bd*2", n: "0 1"` | keyword form: one key per control, with structure from the first key |
| `d(:bass, pattern)` | a slot with any name |
| `hush` | stop everything |
| `mute :d1`, `unmute :d1`, `solo :d2`, `unsolo` | mix |
| `cps 0.6`, `bpm 140` (4 beats per cycle), `cps` | set or get the tempo |
| `once s("cp*4")` | play one cycle, once |
| `show pattern, 2` | print the events of the first 2 cycles |
| `fn(:wob) { \|p\| p.lpf(sine.range(300, 3000).slow(4)) }` | define a new function: `.wob`, `wob` |
| `q` | quit |

If a pattern has an error, Cyclone prints it on one line and **the previous pattern keeps playing**. This covers mini-notation typos, which come with a caret pointing at the problem, and errors raised when the pattern is first queried. If a pattern starts failing later on, Cyclone falls back to the last good pattern in that slot.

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

- **Time:** `fast slow hurry early late rev revv palindrome iter iter_back ply ply_with linger zoom compress focus inside outside ribbon repeat_cycles swing swing_by press segment/seg`
- **Conditional:** `every first_of last_of when within chunk chunk_back fast_chunk sometimes often rarely almost_never almost_always some_cycles never always`
- **Structure:** `struct mask euclid euclid_rot euclid_legato off superimpose layer stack fastcat/seq slowcat/cat timecat/stepcat arrange polymeter/pm brak bite`
- **Stepwise:** `pace take drop expand contract extend replicate stepalt stepearly steplate stack_left stack_right stack_center`
- **Random:** `rand irand perlin choose wchoose randcat degrade degrade_by shuffle scramble seed`
- **Signals:** `sine cosine saw isaw tri square` (bipolar versions end in `2`), `range range2 rangex run`
- **Samples:** `jux jux_by chop striate slice splice loop_at fit`
- **Notes:** `n note scale` (`:minor`, `"e:dorian"`, …), note names (`c a5 eb4 cs`), chords
- **Controls:** every SuperDirt parameter (`s n speed gain pan room size cutoff hcutoff vowel orbit begin end legato …`), plus Strudel aliases (`lpf hpf lpq bpf sz dt dfb att rel …`). They work as methods (`.room(0.3)`), as top-level functions (`room "0 0.3"`), and as keys (`ctrl(s: "bd", room: 0.3)`).

`Cyclone.registry` lists every registered function with its aliases. Each also has a raw `_name` variant whose arguments are not patterned (for example, `_fast(2)`).

### Use as a library

```ruby
require "cyclone"
include Cyclone::DSL

pat = s("bd*2 [sn cp]").every(3) { it.rev }
pat.sort_haps_by_part.first_cycle.each { puts it }
# [ 0 → 1/4 | s:"cp" ]
# [ 1/4 → 1/2 | s:"sn" ]
# [ 1/2 → 3/4 | s:"bd" ]
# [ 3/4 → 1 | s:"bd" ]
pat.query_span(0, 4)               # the Haps of cycles 0 to 4
```

Patterns are immutable functions of time; querying is pure. `Cyclone::Scheduler` and `Cyclone::SuperDirt` are separate. An output is anything that responds to `#call(event)`, and a clock is anything that responds to `now`/`cycle_at`/`time_at`/`cps=`. You can plug in MIDI or Ableton Link that way.

## Differences from Tidal and Strudel

- Names are snake_case (`degrade_by`, `jux_by`), with camelCase aliases where Strudel spells them that way.
- Truthiness follows Tidal: `0`, `false` and `nil` count as false in `struct`, `mask`, `when` and friends.
- There is no Ableton Link yet; the clock is a native monotonic clock.
- Random numbers match Strudel's default ("legacy") generator, so `rand`, `?` and `|` give the same results as Strudel.

## Development

```bash
bundle exec rake test
bundle exec rubocop
```

Most of the test suite is ported from Strudel's own tests (`packages/pattern`, `packages/mini`), so behaviour is checked against Strudel's expected output.

## Credits and license

Cyclone ports the design and algorithms of **Strudel** (© Strudel contributors, AGPL-3.0-or-later) and **TidalCycles** (© Tidal contributors, GPL-3.0). Many thanks to Alex McLean and everyone in the Tidal and Strudel communities.

Cyclone is free software under the **GNU Affero General Public License v3.0 or later**; see [LICENSE](LICENSE).
