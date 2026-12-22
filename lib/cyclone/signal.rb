# frozen_string_literal: true

# This file is part of Cyclone, a Ruby port of the Strudel / TidalCycles pattern language.
# Ported from Strudel <https://codeberg.org/uzu/strudel> (packages/pattern), (C) Strudel contributors,
# and TidalCycles <https://codeberg.org/uzu/tidal>, (C) Tidal contributors.
#
# Cyclone is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

module Cyclone
  # Deterministic random numbers, bit-compatible with Strudel's "legacy" RNG.
  module Rand
    module_function

    TWO32 = 2**32
    TWO31 = 2**31
    SEED_SCALE = 536_870_912

    def i32(x) = ((x + TWO31) % TWO32) - TWO31

    def xorwise(x)
      a = i32(i32(x << 13) ^ x)
      b = i32((a >> 17) ^ a)
      i32(i32(b << 5) ^ b)
    end

    def frac(x) = x - x.truncate

    def time_to_int_seed(t) = xorwise((frac(t / 300.0) * SEED_SCALE).truncate)
    def int_seed_to_rand(x) = x.remainder(SEED_SCALE).to_f / SEED_SCALE

    def rands_at(t, n = 1, seed = 0)
      s = time_to_int_seed(t.to_f + (seed || 0))
      return int_seed_to_rand(s).abs if n == 1

      Array.new(n) do
        r = int_seed_to_rand(s)
        s = xorwise(s)
        r
      end
    end
  end

  class << self
    # A continuous pattern, sampled from +fn+ at the start of each query.
    def signal(&fn)
      Pattern.new do |st|
        [Hap.new(nil, st.span, fn.arity == 1 ? fn.call(st.span.begin) : fn.call(st.span.begin, st.controls))]
      end
    end

    def saw = @saw ||= signal { (it % 1).to_f }
    def isaw = @isaw ||= signal { 1 - (it % 1).to_f }
    def sine2 = @sine2 ||= signal { Math.sin(Math::PI * 2 * it) }
    def sine = @sine ||= sine2.from_bipolar
    def cosine = @cosine ||= sine._early(Rational(1, 4))
    def cosine2 = @cosine2 ||= sine2._early(Rational(1, 4))
    def square = @square ||= signal { ((it * 2) % 2).floor }
    def isquare = @isquare ||= signal { 1 - ((it * 2) % 2).floor }
    def tri = @tri ||= fastcat(saw, isaw)
    def itri = @itri ||= fastcat(isaw, saw)
    def time = @time ||= signal { it }
    %i[saw isaw square isquare tri itri].each { |n| define_method(:"#{n}2") { public_send(n).to_bipolar } }

    def rand = @rand ||= signal { |t, c| Rand.rands_at(t, 1, c[:rand_seed]) }
    def rand2 = rand.to_bipolar
    def brand_by(p) = reify(p).fmap { |pr| rand.fmap { it < pr } }.inner_join
    def brand = brand_by(0.5)
    def irand(n) = reify(n).fmap { |i| rand.fmap { (it * i).truncate } }.inner_join

    def perlin = @perlin ||= signal { |t, c| perlin_at(t.to_f, c[:rand_seed] || 0) }

    def perlin_at(t, seed)
      ta = t.floor
      x = t - ta
      smoother = (6 * (x**5)) - (15 * (x**4)) + (10 * (x**3))
      ra = Rand.rands_at(ta, 1, seed)
      rb = Rand.rands_at(ta + 1, 1, seed)
      ra + (smoother * (rb - ra))
    end

    # 0, 1 .. n-1 over a cycle.
    def run(n) = reify(n).fmap { |k| saw._range(0, k).fmap(&:floor)._segment(k) }.inner_join

    def randrun(n)
      n = n.to_i
      signal do |t, c|
        rands = Array(Rand.rands_at(t.floor + 0.5, n, c[:rand_seed]))
        order = rands.each_with_index.sort_by(&:first).map(&:last)
        order[((t - t.floor) * n).floor % n]
      end._segment(n)
    end

    def choose_with(pat, xs) = choose_raw(pat, xs).outer_join
    def choose_in_with(pat, xs) = choose_raw(pat, xs).inner_join
    def choose(*xs) = choose_with(rand, xs)
    def choose_in(*xs) = choose_in_with(rand, xs)
    def choose_cycles(*xs) = choose_in_with(rand._segment(1), xs)

    # pairs: [value, weight], ...
    def wchoose(*pairs) = wchoose_with(rand, pairs).outer_join
    def wchoose_cycles(*pairs) = wchoose_with(rand._segment(1), pairs).inner_join

    private

    def choose_raw(pat, xs)
      xs = xs.flatten(1).map { reify(it) }
      return silence if xs.empty?

      pat._range(0, xs.size).fmap { xs[it.floor.clamp(0, xs.size - 1)] }
    end

    def wchoose_with(pat, pairs)
      values = pairs.map { reify(it[0]) }
      total = pairs.sum { it[1].to_f }
      cumulative = pairs.each_with_object([]) { |(_, w), acc| acc << ((acc.last || 0) + w.to_f) }
      pat.fmap { |r| values[cumulative.index { it > r * total } || (values.size - 1)] }
    end
  end

  register(%i[to_bipolar toBipolar]) { |pat| pat.fmap { (it * 2) - 1 } }
  register(%i[from_bipolar fromBipolar]) { |pat| pat.fmap { (it + 1) / 2.0 } }
  register(:range) { |min, max, pat| pat.fmap { (it * (max - min)) + min } }
  register(:rangex) { |min, max, pat| pat._range(Math.log(min), Math.log(max)).fmap { Math.exp(it) } }
  register(:range2) { |min, max, pat| pat.from_bipolar._range(min, max) }
  register(:round) { |pat| pat.fmap { Operators.numeric(it).round } }
  register(:floor) { |pat| pat.fmap { Operators.numeric(it).floor } }
  register(:ceil) { |pat| pat.fmap { Operators.numeric(it).ceil } }

  register(:seed) do |n, pat|
    Pattern.new(pat.steps) { |st| pat.query(st.set_controls(rand_seed: n)) }
  end

  register(%i[degrade_by_with degradeByWith]) do |with_pat, x, pat|
    pat.fmap { |a| ->(_) { a } }.app_left(Cyclone.reify(with_pat).filter_values { it > x })
  end
  register(%i[degrade_by degradeBy deg_by], preserve_steps: true) { |x, pat| pat._degrade_by_with(Cyclone.rand, x) }
  register(%i[undegrade_by undegradeBy], preserve_steps: true) do |x, pat|
    pat._degrade_by_with(Cyclone.rand.fmap { 1 - it }, x)
  end
  register(%i[degrade deg], preserve_steps: true) { |pat| pat._degrade_by(0.5) }
  register(:undegrade, preserve_steps: true) { |pat| pat._undegrade_by(0.5) }

  register(%i[sometimes_by sometimesBy]) do |x, f, pat|
    f = Cyclone.to_fn(f)
    Cyclone.stack(pat._degrade_by(x), f.call(pat._undegrade_by(1 - x)))
  end
  register(%i[some_cycles_by someCyclesBy]) do |x, f, pat|
    f = Cyclone.to_fn(f)
    Cyclone.stack(pat._degrade_by_with(Cyclone.rand._segment(1), x),
                  f.call(pat._degrade_by_with(Cyclone.rand.fmap { 1 - it }._segment(1), 1 - x)))
  end
  { sometimes: 0.5, often: 0.75, rarely: 0.25, almost_never: 0.1, almost_always: 0.9 }.each do |name, p|
    camel = name.to_s.gsub(/_(\w)/) { ::Regexp.last_match(1).upcase }.to_sym
    register([name, camel].uniq) { |f, pat| pat._sometimes_by(p, f) }
  end
  register(%i[some_cycles someCycles]) { |f, pat| pat._some_cycles_by(0.5, f) }
  register(:never) { |_f, pat| pat }
  register(:always) { |f, pat| Cyclone.to_fn(f).call(pat) }

  rearrange = lambda do |ipat, n, pat|
    pats = (0...n).map { |i| pat._zoom(Rational(i, n), Rational(i + 1, n)) }
    ipat.fmap { |i| pats[i]._repeat_cycles(n)._fast(n) }.inner_join
  end
  register(:shuffle) { |n, pat| rearrange.call(Cyclone.randrun(n), n.to_i, pat) }
  register(:scramble) { |n, pat| rearrange.call(Cyclone.irand(n.to_i)._segment(n), n.to_i, pat) }

  class Pattern
    def choose(*xs) = Cyclone.choose_with(self, xs)
  end

  module DSL
    %i[saw saw2 isaw isaw2 sine sine2 cosine cosine2 square square2 isquare isquare2 tri tri2 itri itri2
       time rand rand2 brand perlin].each do |name|
      define_method(name) { Cyclone.public_send(name) }
    end
    %i[irand run randrun brand_by choose choose_in choose_cycles wchoose wchoose_cycles].each do |name|
      define_method(name) { |*args| Cyclone.public_send(name, *args) }
    end
    def signal(&) = Cyclone.signal(&)
    alias randcat choose_cycles
    alias wrandcat wchoose_cycles
  end
end
