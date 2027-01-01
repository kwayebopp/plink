## [Unreleased]

### Added

- Functions from Tidal and Strudel that were missing: `echo`, `stut`, `ghost`, `ghost_by`, `ghost_with`, `chew`, `fix`, `unfix`, `contrast`, `sew`, `stitch`, `rot`, `rolled`, `rolled_by`, `quantise`, `qfloor`, `qceil`, `euclid_off`/`eoff`, `euclid_full`, plus the aliases `somecycles` and `cycle_choose`.
- `unhush` brings back the slots, their history and solo that `hush` stopped. A slot played since keeps its new pattern.
- `d1` and `once` refuse a pattern whose first cycle takes longer than a second to compute, so a pattern that hangs can't freeze the REPL.
- `within_` (Tidal's `within'`) and `within_split` (Strudel's `within`).
- `arp` takes Tidal's mode names (`up`, `down`, `updown`, `converge`, `pinkyup` …) as well as note indices.
- `plink --listen [port]`: editors send code over a local port and get results, errors and later failures back as JSON. See `docs/listen.md`.
- Live highlights: over `plink --listen`, an editor can ask which words of mini-notation are sounding. The `color` control picks the highlight's color. A client can also ask for every note played, for a piano roll.
- Playing on an Ebb pattern server: `plink --ebb [host:port]`, or `connect` in the REPL. Patterns go over as call trees (`Pattern#to_tree`), and REPL commands are sent to Ebb.
- `mirror` (alias `flip`): melodic inversion. Each note is reflected around an axis note, C by default, so intervals change direction but keep their size. Used before `scale`, it inverts scale degrees instead. `-pat` now inverts notes around C rather than failing on control patterns.
- Chord modifiers `'d2` (the second note from the top drops an octave, as in jazz "drop 2") and `'no5` (leaves out a chord degree; `'no1` gives a rootless voicing): `note("ef4'13'no1'no5'no11'd1")`.

- Mixer strips: `mix :d1, level: 0.8, filter: -0.4, reverb: 0.3, delay: 0.2` changes everything a slot plays, and stays when its pattern changes. Over `plink --listen`, an editor can set strips, mute and solo, and follow every change. See `docs/listen.md`.

### Changed

- `d1` to `d12` each play on their own SuperDirt orbit (0 to 11), as in Tidal. Until now every slot shared orbit 0, so the last `room` or `delay` setting applied to all of them. `cut` groups no longer work across slots; add `.orbit(0)` to both for the old behaviour.
- `within` follows Tidal instead of Strudel: the function is applied to the whole pattern and its result cut to the window, which no longer includes its end. `within(0, 0.5, fast(2))` now plays double time in the first half only. Strudel's version is `within_split`.

### Fixed

- `plink --ebb set.rb` took the file name for the server's address.
- `struct`, `mask` and `euclid` on control patterns (`s("bd").euclid(3, 8)`) kept every step and merged `value: true/false` into the events. They now keep only the "on" steps.

## [0.2.0] - 2026-12-22

A full rewrite, and a new name: the project was called Cyclone up to 0.1.0.

### Added

- Pattern engine ported from Strudel's `packages/pattern`:
  - state-based queries
  - step counts (`pace`, `take`, `drop`, `expand`, `polymeter`, `stepcat` …)
  - `register` for patterned, curried functions
  - hap context with source locations
  - operator alignments (`.add.out`, `.squeeze`, `.reset` …)
- Mini-notation parser: the full Strudel/krill syntax, plus chords like `c'maj`.
- Signals and randomness, bit-compatible with Strudel's default RNG.
- Euclidean rhythms, sample functions (`jux`, `chop`, `striate`, `slice`, `splice`, `loop_at`), note names, chords and scales.
- A control for every SuperDirt parameter, plus Strudel aliases and a keyword form: `ctrl(s: "bd", room: 0.3)`.
- Native monotonic clock, lookahead scheduler, pure-Ruby OSC encoder, SuperDirt output.
- `exe/plink` REPL:
  - `d1` … `d16`, `hush`, `mute`, `solo`, `cps`, `bpm`, `once`, `fn`
  - String pattern methods (`"bd sn".fast(2).s`)
  - `--watch` mode, for live coding from any editor
  - starts SuperCollider and SuperDirt when they aren't running, and stops them on exit, even after `kill -9` (`--no-boot` to skip)
- After a stall (laptop sleep, a slow pattern, GC) the scheduler skips the missed events instead of sending them all at once, late.
- When a pattern fails while playing, its slot goes back to its previous pattern (each slot keeps its last 8) without dropping a cycle. Other slots are untouched.
- Checks for likely mistakes. A control map passed to `s`/`n`/`note`, or a non-number given to `fast`, `slow`, `hurry` or `ply`, is rejected, so the previous pattern keeps playing. A misspelled control name gets a "did you mean" warning.
- Test suite, largely ported from Strudel's.

### Changed

- Requires Ruby 4.0 or later; YJIT is enabled at startup.
- Licensed AGPL-3.0-or-later, following Strudel (AGPL-3.0) and Tidal (GPL-3.0).

### Removed

- Sorbet and the PyCall/Python dependency (Ableton Link and liblo).

## [0.1.0] - 2022-01-15

- Initial release
