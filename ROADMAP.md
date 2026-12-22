# Roadmap

Ideas for Plink, roughly in order of interest. Nothing here is promised.

## Live blocks (Sonic Pi-style)

Write a pattern as steps in plain Ruby, in the style of Sonic Pi's `live_loop`, and get an ordinary pattern back:

```ruby
d1 live { |c|               # runs once per cycle; c is the cycle number
  play s: "bd"
  wait 1/4r                 # moves a virtual clock forward within the cycle
  play s: "sn", gain: 0.8 if c.even?
  wait 1/4r
  play s: "hh*4"            # a pattern can be played in a slot too
}
```

When the scheduler asks for a cycle, Plink runs the block with a virtual clock. `play` records an event at the current position and `wait` moves it forward. The recorded events become that cycle's haps. The result is a normal `Pattern`, so `fast`, `jux`, `|`, the per-slot fallback and the error checks still apply.

It suits music where what happens next depends on what came before:
- pieces that grow over many cycles;
- melodies with memory, such as Markov chains or random walks;
- rule-based rhythms, such as cellular automata or L-systems;
- song structure by cycle count (intro, build, drop);
- call and response;
- uneven or free timing.

To work out:
- **One run per cycle.** The scheduler asks for a cycle in slices, so the block should run once per cycle and its result be cached.
- **Repeatable randomness.** `rand` inside the block is seeded by the cycle number, so asking for a cycle again gives the same events.
- **State between cycles.** Counters and a last note, for example. Decide how state survives redefining the block with `d1`, and what happens when cycles are asked for out of order.
- **Limits.** The block can't wait for real, and side effects aren't guaranteed to run exactly once.
- **Naming.** `live`, `play` and `wait`, or names closer to Sonic Pi's (`sleep` is taken by Ruby).

## Other ideas

- **MIDI output**, through a gem such as `unimidi`. It needs an output class next to SuperDirt's, and a mapping from controls to notes and CC messages.
- **Ableton Link**, through `ffi` and `abl_link`, behind the existing `Clock` interface. This would sync tempo and phase with other apps and players.
- **Patterns as `Enumerable`.** An `each_cycle` method and lazy enumerators, so Ruby's collection methods work on patterns, for analysis and for MIDI file export.
- **Ensemble mode with Ebb.** Turn the Ruby DSL into a tree of function calls and send it to an Ebb server that owns the clock and SuperDirt. Blocks would be recorded by running them on a placeholder pattern; a block that does anything else is refused. It waits on Ebb's message format.
- **Tidal's transitions**: `xfade`, `jump_in`, `clutch` and `anticipate`, for moving between patterns in a slot.
- **Strudel's `voicing`**, which needs its voicing dictionaries.
- **`round` matching Strudel for negative halves.** Strudel uses `Math.round`, which rounds halves toward +∞; Plink rounds them away from zero.
