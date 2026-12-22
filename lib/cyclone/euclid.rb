# frozen_string_literal: true

# This file is part of Cyclone, a Ruby port of the Strudel / TidalCycles pattern language.
# Ported from Strudel <https://codeberg.org/uzu/strudel> (packages/pattern), (C) Strudel contributors,
# and TidalCycles <https://codeberg.org/uzu/tidal>, (C) Tidal contributors.
#
# Cyclone is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

module Cyclone
  module Euclid
    module_function

    # Bjorklund's algorithm: +ons+ onsets spread over +steps+ steps.
    def bjorklund(ons, steps, rotation = 0)
      invert = ons.negative?
      ons = ons.abs
      offs = steps - ons
      result = bjork([ons, offs], [Array.new(ons) { [1] }, Array.new(offs) { [0] }])
      pattern = result[1][0].flatten + result[1][1].flatten
      pattern = pattern.map { 1 - it } if invert
      rotation.zero? ? pattern : pattern.rotate(-rotation)
    end

    def bjork(n, x)
      ons, offs = n
      return [n, x] if [ons, offs].min <= 1

      bjork(*(ons > offs ? left(n, x) : right(n, x)))
    end

    def left(n, x)
      ons, offs = n
      xs, ys = x
      a = xs.take(offs)
      b = xs.drop(offs)
      [[offs, ons - offs], [a.zip(ys).map { |p, q| p + q }, b]]
    end

    def right(n, x)
      ons, offs = n
      xs, ys = x
      a = ys.take(ons)
      b = ys.drop(ons)
      [[ons, offs - ons], [xs.zip(a).map { |p, q| p + (q || []) }, b]]
    end

    def euclid(pulses, steps, rotation, pat)
      pulses = pulses.to_i
      steps = steps.to_i
      rotation = rotation.to_i
      return Cyclone.silence if steps.zero? || pulses.zero?

      cycles = (pulses.abs.to_f / steps.abs).ceil
      total = cycles * steps
      return legato(pulses, -total, rotation, pat._fast(cycles))._slow(cycles) if total.negative?

      pat._fast(cycles).struct(Cyclone.fastcat(*bjorklund(pulses, total, rotation).map { it == 1 }))._slow(cycles)
    end

    def legato(pulses, steps, rotation, pat)
      bin = bjorklund(pulses, steps, 0)
      first = bin.index(1)
      bin = bin.rotate(first)
      steps = steps.abs
      gapless = bin.join.split("1", -1).drop(1).map { [it.length + 1, true] }
      pat.struct(Cyclone.timecat(*gapless)._late(Rational(rotation + first, steps)))
    end
  end

  euclid_steps = lambda do |pulses, steps, rotation, pat, negate|
    joined = lambda do |*vals, p|
      ps, st, rot = vals
      Euclid.euclid(ps, negate ? -st.to_i : st, rot, p)
    end
    args = [pulses, steps, rotation].map { Cyclone.reify(it) }
    result =
      if args.all?(&:pure?)
        joined.call(*args.map(&:pure_value), pat)
      else
        Cyclone.sequence_p(args).fmap { |vals| joined.call(*vals, pat) }.inner_join
      end
    steps.pure? ? result.set_steps(steps.pure_value.to_i.abs) : result
  end

  register(:euclid, patternify: false) { |p, s, pat| euclid_steps.call(p, s, Cyclone.pure(0), pat, false) }
  register(%i[euclid_rot euclidRot euclidrot], patternify: false) do |p, s, r, pat|
    euclid_steps.call(p, s, r, pat, false)
  end
  register(%i[euclid_legato euclidLegato], patternify: false) do |p, s, pat|
    euclid_steps.call(p, s, Cyclone.pure(0), pat, true)
  end
  register(%i[euclid_legato_rot euclidLegatoRot], patternify: false) do |p, s, r, pat|
    euclid_steps.call(p, s, r, pat, true)
  end
  register(:bjork) do |euc, pat|
    pulses, steps, rot = Array(euc)
    Euclid.euclid(pulses, steps || pulses, rot || 0, pat)
  end
end
