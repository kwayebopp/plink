# frozen_string_literal: true

# This file is part of Cyclone, a Ruby port of the Strudel / TidalCycles pattern language.
# Ported from Strudel <https://codeberg.org/uzu/strudel> (packages/pattern), (C) Strudel contributors,
# and TidalCycles <https://codeberg.org/uzu/tidal>, (C) Tidal contributors.
#
# Cyclone is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

module Cyclone
  # Stereo and sample-manipulation functions for control patterns.

  # Plays the pattern on the left, and +f+ applied to it on the right.
  register(%i[jux_by juxBy juxby]) do |by, f, pat|
    by = by.to_f / 2
    pan = ->(v, d) { v.merge(pan: (v[:pan] || 0.5) + d) }
    left = pat.fmap { pan.call(it, -by) }
    right = pat.fmap { pan.call(it, by) }
    Cyclone.stack(left, Cyclone.to_fn(f).call(right))
  end
  register(:jux) { |f, pat| pat._jux_by(1, f) }

  # Cuts each event into +n+ parts, each playing part of the sample.
  register(:chop) do |n, pat|
    n = n.to_i
    slices = (0...n).map { |i| { begin: Rational(i, n), end: Rational(i + 1, n) } }
    merge = lambda do |a, b|
      if a[:begin] && a[:end]
        d = a[:end] - a[:begin]
        b = { begin: a[:begin] + (b[:begin] * d), end: a[:begin] + (b[:end] * d) }
      end
      a.merge(b)
    end
    pat.squeeze_bind { |o| Cyclone.fastcat(*slices.map { |sl| merge.call(o, sl) }) }
       .set_steps(pat.steps && (pat.steps * n))
  end

  # Interlaces parts of each sample: part 1 of every event, then part 2...
  register(:striate) do |n, pat|
    n = n.to_i
    pat.set(Cyclone.slowcat(*(0...n).map { |i| { begin: Rational(i, n), end: Rational(i + 1, n) } }))._fast(n)
  end

  # Chops samples into +n+ parts and plays them by index: s("bev").slice(8, "0 .. 7")
  register(:slice, patternify: false) do |npat, ipat, opat|
    npat.inner_bind do |n|
      ipat.outer_bind do |i|
        opat.outer_bind do |o|
          o = { s: o } unless o.is_a?(Hash)
          i = Operators.numeric(i)
          b, e = n.is_a?(Array) ? [n[i], n[i + 1]] : [Rational(i.to_i, n.to_i), Rational(i.to_i + 1, n.to_i)]
          Cyclone.pure(o.merge(begin: b, end: e, _slices: n))
        end
      end
    end
  end

  # Like slice, but sets speed so each part fits its event.
  register(:splice, patternify: false) do |npat, ipat, opat|
    sliced = opat.slice(npat, ipat)
    sliced.with_hap do |h|
      v = h.value
      n = v[:_slices]
      n = n.size - 1 if n.is_a?(Array)
      d = h.whole.duration
      h.set_value(v.merge(speed: (1.0 / n / d) * (v[:speed] || 1), unit: "c"))
    end
  end

  # Fits a sample to +factor+ cycles.
  register(%i[loop_at loopAt]) do |factor, pat|
    factor = Time.to_r(factor)
    pat.fmap { |v| v.merge(speed: (1 / factor).to_f * (v[:speed] || 1), unit: "c") }._slow(factor)
  end

  register(%i[fit]) do |n, pat|
    pat.fmap { |v| v.merge(speed: 1.0 / n.to_f * (v[:speed] || 1), unit: "c") }
  end
end
