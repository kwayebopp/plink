# frozen_string_literal: true

# This file is part of Plink, a Ruby port of the Strudel / TidalCycles pattern language.
# Ported from Strudel <https://codeberg.org/uzu/strudel> (packages/core/controls.mjs), (C) Strudel
# contributors, and TidalCycles <https://codeberg.org/uzu/tidal> (Sound.Tidal.UI), (C) Tidal contributors.
#
# Plink is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

# Functions that need controls (gain, speed ...) or that Tidal has and
# Strudel lacks.
module Plink
  # -- echoes (Strudel) ------------------------------------------------------

  # echo(times, time, feedback): +times+ copies, each +time+ cycles later
  # and with gain multiplied by +feedback+ once more.
  register(:echo) do |times, time, feedback, pat|
    pat._echo_with(times, time, ->(p, i) { p.gain(feedback.to_f**i) })
  end

  # Like echo, with the last two arguments swapped (Tidal's order).
  register(:stut) do |times, feedback, time, pat|
    pat._echo_with(times, time, ->(p, i) { p.gain(feedback.to_f**i) })
  end

  # -- ghost notes (Tidal) -----------------------------------------------------

  # Adds two copies of the pattern, +time+ * 1.5 and +time+ * 2.5 cycles
  # later, each passed through +f+.
  register(%i[ghost_with ghostWith], patternify: false) do |time, f, pat|
    f = Plink.to_fn(f)
    time = Plink.reify(time)
    Plink.stack(pat, f.call(pat).late(time.mul(1.5)), f.call(pat).late(time.mul(2.5)))
  end

  # Quieter, shorter, higher copies +time+ cycles after each event, like
  # ghost notes in drumming.
  register(%i[ghost_by ghostBy], patternify: false) do |time, pat|
    pat.ghost_with(time, lambda { |p|
      p.mul(Plink.ctrl(gain: 0.7)).set(Plink.ctrl(end: 0.2)).mul(Plink.ctrl(speed: 1.25))
    })
  end

  register(:ghost) { |pat| pat.ghost_by(Rational(1, 8)) }

  # -- chew (Tidal) ------------------------------------------------------------

  # Like bite, but also changes the playback speed of each piece to match
  # how much it was squeezed or stretched.
  register(:chew, patternify: false) do |npat, ipat, pat|
    ipat = Plink.reify(ipat)
    Plink.reify(npat).fmap do |n|
      n = n.to_i
      ipat.with_hap do |h|
        i = h.value.to_i % n
        piece = pat._zoom(Rational(i, n), Rational(i + 1, n))
        h.set_value(piece.mul(Plink.ctrl(speed: (1 / h.whole_or_part.duration).to_f)))
      end.squeeze_join.div(Plink.ctrl(speed: n.to_f))
    end.inner_join
  end

  # -- fix, unfix, contrast (Tidal) -------------------------------------------

  # Splits the pattern by whether each event's controls include those in
  # +match+ (a control map, or a pattern of them), applies +f+ to the
  # events that match and +g+ to the rest:
  #   s("bd sn").contrast({ s: "sn" }, ->(p) { p.crush(4) }, ->(p) { p.room(0.5) })
  register(:contrast, patternify: false) do |match, f, g, pat|
    match = Plink.reify(match.is_a?(Hash) ? Plink.pure(match) : match)
    tagged = pat.with_haps do |haps, st|
      haps.map do |h|
        at = h.whole_or_part.begin
        wanted = match.query(st.set_span(TimeSpan.new(at, at))).map(&:value)
        h.set_value([wanted.any? { Plink.controls_match?(it, h.value) }, h.value])
      end
    end
    matched = tagged.filter_values(&:first).fmap(&:last)
    unmatched = tagged.filter_values { !it.first }.fmap(&:last)
    Plink.stack(Plink.to_fn(f).call(matched), Plink.to_fn(g).call(unmatched))
  end

  # Applies +f+ only to events whose controls include +match+:
  #   s("bd sn").fix(s: "sn") { it.speed(2) }
  register(:fix, patternify: false) { |match, f, pat| pat.contrast(match, f, ->(p) { p }) }

  # Applies +f+ only to events whose controls don't include +match+.
  register(:unfix, patternify: false) { |match, f, pat| pat.contrast(match, ->(p) { p }, f) }

  class << self
    # Every control in +want+ is in +have+ with an equal value (numbers
    # compared as numbers, so n: 1 matches n: 1.0).
    def controls_match?(want, have)
      return false unless want.is_a?(Hash) && have.is_a?(Hash)

      want.all? do |k, v|
        have.key?(k) && (v.is_a?(Numeric) && have[k].is_a?(Numeric) ? v == have[k] : v.to_s == have[k].to_s)
      end
    end
  end

  # -- sew, stitch (Tidal) -----------------------------------------------------

  class Pattern
    # Where +bools+ is true plays self, where false plays +other+. The
    # structure comes from self and +other+.
    def sew(bools, other)
      bools = Plink.reify(bools)
      Plink.stack(mask(bools), Plink.reify(other).mask(bools.inv))
    end

    # As sew, but the structure comes from +bools+.
    def stitch(bools, other)
      bools = Plink.reify(bools)
      Plink.stack(struct(bools), Plink.reify(other).struct(bools.inv))
    end
  end

  module DSL
    # sew("t f", a, b), in Tidal's argument order.
    def sew(bools, a, b) = Plink.reify(a).sew(bools, b)
    def stitch(bools, a, b) = Plink.reify(a).stitch(bools, b)
  end

  # -- rot (Tidal) -------------------------------------------------------------

  # Shifts each cycle's values +n+ events to the left, keeping the rhythm:
  # rot(1) on "a b c" gives "b c a".
  register(:rot) do |n, pat|
    n = n.to_i
    Pattern.new(pat.steps) do |st|
      cycle = Time.whole_cycle(st.span.begin)
      haps = pat.defragment_haps.query(st.set_span(cycle))
                .sort_by { [it.whole.begin, it.whole.end, it.part.begin] }
      values = haps.map(&:value).rotate(n)
      haps.zip(values).filter_map do |h, v|
        part = h.part.intersection(st.span)
        Hap.new(h.whole, part, v, h.context) if part
      end
    end.split_queries
  end

  # -- rolled (Tidal) ----------------------------------------------------------

  # Strums chords: events that start together are spread over +t+ of their
  # length, lowest first (highest first when +t+ is negative).
  register(%i[rolled_by rolledBy]) do |t, pat|
    t = R.to_r(t)
    next pat if t.zero?

    pat.with_haps do |haps, _|
      haps.chunk_while { |a, b| a.whole == b.whole }.flat_map do |group|
        group = group.reverse if t.negative?
        group.each_with_index.filter_map do |h, i|
          next h if i.zero? || h.whole.nil?

          shift = h.whole.duration * t.abs / group.size * i
          whole = TimeSpan.new(h.whole.begin + shift, h.whole.end)
          part = h.part.intersection(whole)
          Hap.new(whole, part, h.value, h.context) if part
        end
      end
    end
  end

  register(:rolled) { |pat| pat._rolled_by(Rational(1, 4)) }

  # -- quantise (Tidal) --------------------------------------------------------

  # Rounds numbers to the nearest 1/+n+ (quantise(1) rounds to integers).
  # Halves go to the even neighbour, as Haskell's round does in Tidal:
  # 0.5, 1.5, 2.5 become 0, 2, 2. qfloor and qceil round down and up.
  { quantise: ->(r) { r.round(half: :even) }, qfloor: :floor.to_proc, qceil: :ceil.to_proc }.each do |name, how|
    register(name) do |n, pat|
      n = R.to_r(n)
      pat.fmap { |x| (how.call(R.to_r(x) * n) / n).then { it.denominator == 1 ? it.to_i : it.to_f } }
    end
  end

  # -- mirror ----------------------------------------------------------------

  # Melodic inversion: every note is reflected around +axis+ (a number or a
  # note name, 0 = C by default), so intervals keep their size and change
  # direction. C E G mirrored around C is C Ab F; around G it is D Bb G.
  # Applied before scale, it inverts scale degrees instead (diatonic
  # inversion): n("0 2 4").mirror.scale(:major) is C A F. Plain numbers are
  # reflected too; -pat is mirror(0).
  register(%i[mirror flip]) do |axis, pat|
    axis = Tonal.note_num(axis.to_s) unless axis.is_a?(Numeric)
    pat.fmap { Plink.mirror_value(it, axis) }
  end

  class Pattern
    %i[mirror flip].each do |name|
      patterned = instance_method(name)
      define_method(name) { |axis = 0| patterned.bind_call(self, axis) }
    end
  end

  class << self
    # Reflects a note number (or a control map's note / n) around +axis+.
    # Other values pass through.
    def mirror_value(v, axis)
      case v
      when Numeric then (2 * axis) - v
      when Hash
        key = Operators::NOTE_KEYS.find { v.key?(it) }
        key ? v.merge(key => (2 * axis) - Operators.numeric(v[key])) : v
      else v
      end
    end
  end

  # -- euclid_off, euclid_full (Tidal) ----------------------------------------

  # Tidal's euclidOff: the rhythm starts +rot+ steps in, i.e. shifted left.
  # (Strudel's euclid_rot shifts the other way.)
  register(%i[euclid_off euclidOff eoff]) do |pulses, steps, rot, pat|
    next Plink.silence if steps.to_i.zero?

    pat.euclid(pulses, steps)._early(Rational(rot.to_i, steps.to_i))
  end

  # euclid on self, and +other+ on the steps in between.
  register(%i[euclid_full euclidFull], patternify: false) do |pulses, steps, other, pat|
    Plink.stack(pat.euclid(pulses, steps), Plink.reify(other).euclid(Plink.reify(pulses).fmap { -it.to_i }, steps))
  end

  # -- aliases -----------------------------------------------------------------

  class Pattern
    alias somecycles some_cycles
    alias somecycles_by some_cycles_by
  end

  class << self
    alias cycle_choose choose_cycles
  end

  module DSL
    def somecycles(...) = some_cycles(...)
    def cycle_choose(*xs) = Plink.choose_cycles(*xs)
  end
end
