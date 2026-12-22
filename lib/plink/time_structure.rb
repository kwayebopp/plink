# frozen_string_literal: true

# This file is part of Plink, a Ruby port of the Strudel / TidalCycles pattern language.
# Ported from Strudel <https://codeberg.org/uzu/strudel> (packages/pattern), (C) Strudel contributors,
# and TidalCycles <https://codeberg.org/uzu/tidal>, (C) Tidal contributors.
#
# Plink is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

module Plink
  R = Plink::Time
  private_constant :R

  register(:compress) do |b, e, pat|
    b = R.to_r(b)
    e = R.to_r(e)
    next Plink.silence if b > e || b > 1 || e > 1 || b.negative? || e.negative?

    pat._fast_gap(1 / (e - b))._late(b)
  end

  register(%i[compress_span compressSpan]) { |span, pat| pat._compress(span.begin, span.end) }

  register(%i[fast_gap fastGap fastgap]) do |factor, pat|
    factor = R.to_r(factor)
    qf = lambda do |span|
      cycle = R.sam(span.begin)
      bpos = [(span.begin - cycle) * factor, 1].min
      epos = [(span.end - cycle) * factor, 1].min
      bpos >= 1 ? nil : TimeSpan.new(cycle + bpos, cycle + epos)
    end
    ef = lambda do |hap|
      b = hap.part.begin
      e = hap.part.end
      cycle = R.sam(b)
      new_part = TimeSpan.new(cycle + [(b - cycle) / factor, 1].min, cycle + [(e - cycle) / factor, 1].min)
      new_whole = hap.whole && TimeSpan.new(new_part.begin - ((b - hap.whole.begin) / factor),
                                            new_part.end + ((hap.whole.end - e) / factor))
      Hap.new(new_whole, new_part, hap.value, hap.context)
    end
    pat.with_query_span_maybe(&qf).with_hap(&ef).split_queries
  end

  register(:focus) do |b, e, pat|
    b = R.to_r(b)
    e = R.to_r(e)
    pat._early(R.sam(b))._fast(1 / (e - b))._late(b)
  end

  register(%i[focus_span focusSpan]) { |span, pat| pat._focus(span.begin, span.end) }

  # A number from a function argument. Anything else, e.g. fast("x"),
  # raises, so d1 keeps the slot's working pattern.
  def self.factor(x, fn)
    return R.to_r(x) if x.is_a?(Numeric) || (x.is_a?(String) && x.match?(%r{\A\s*-?\d+(\.\d+)?(/\d+)?\s*\z}))

    raise ArgumentError, "#{fn}(#{x.inspect}): expected a number"
  end

  register(:fast, preserve_steps: true) do |factor, pat|
    factor = Plink.factor(factor, :fast)
    next Plink.silence if factor.zero?
    next pat._fast(-factor).rev if factor.negative?

    pat.with_query_time { it * factor }.with_hap_time { it / factor }
  end

  register(%i[slow sparsity]) do |factor, pat|
    factor = Plink.factor(factor, :slow)
    factor.zero? ? Plink.silence : pat._fast(1 / factor)
  end

  register(:hurry) do |factor, pat|
    factor = Plink.factor(factor, :hurry)
    factor = factor.denominator == 1 ? factor.to_i : factor.to_f # speed is sent to SuperDirt as is
    pat._fast(factor).fmap do |v|
      v.is_a?(Hash) ? v.merge(speed: (v[:speed] || 1) * factor) : v
    end
  end

  register(:early, preserve_steps: true) do |offset, pat|
    offset = R.to_r(offset)
    pat.with_query_time { it + offset }.with_hap_time { it - offset }
  end

  register(:late, preserve_steps: true) { |offset, pat| pat._early(-R.to_r(offset)) }

  register(:inside) { |factor, f, pat| Plink.to_fn(f).call(pat._slow(factor))._fast(factor) }
  register(:outside) { |factor, f, pat| Plink.to_fn(f).call(pat._fast(factor))._slow(factor) }

  register(%i[last_of lastOf]) do |n, f, pat|
    n = n.to_i
    Plink.slowcat_prime(*Array.new(n - 1, pat), Plink.to_fn(f).call(pat))
  end

  register(%i[every first_of firstOf]) do |n, f, pat|
    n = n.to_i
    Plink.slowcat_prime(Plink.to_fn(f).call(pat), *Array.new(n - 1, pat))
  end

  register(:apply) { |f, pat| Plink.to_fn(f).call(pat) }

  register(:zoom) do |s, e, pat|
    s = R.to_r(s)
    e = R.to_r(e)
    next Plink.nothing if s >= e

    d = e - s
    pat.with_query_span { |sp| sp.with_cycle { (it * d) + s } }
       .with_hap_span { |sp| sp.with_cycle { (it - s) / d } }
       .split_queries.set_steps(pat.steps && (pat.steps * d))
  end

  register(%i[zoom_arc zoomArc]) { |span, pat| pat._zoom(span.begin, span.end) }

  register(:linger, preserve_steps: true) do |t, pat|
    t = R.to_r(t)
    if t.zero? then Plink.silence
    elsif t.negative? then pat._zoom(t + 1, 1)._slow(-t)
    else pat._zoom(0, t)._slow(t)
    end
  end

  register(:bite, patternify: false) do |npat, ipat, pat|
    ipat.fmap do |i|
      lambda do |n|
        a = (R.to_r(i) / n) % 1
        pat._zoom(a, a + (Rational(1) / n))
      end
    end.app_left(npat).squeeze_join
  end

  register(%i[segment seg]) { |rate, pat| pat.struct(Plink.pure(true)._fast(rate)).set_steps(rate) }

  register(%i[invert inv], preserve_steps: true) { |pat| pat.fmap { !Plink.truthy?(it) } }

  register(:when) { |on, f, pat| Plink.truthy?(on) ? Plink.to_fn(f).call(pat) : pat }

  register(:off) { |time, f, pat| Plink.stack(pat, Plink.to_fn(f).call(pat._late(time))) }

  register(:brak) do |pat|
    pat.when(Plink.slowcat(false, true), ->(x) { Plink.fastcat(x, Plink.silence)._late(Rational(1, 4)) })
  end

  register(:rev, patternify: false, preserve_steps: true) do |pat|
    Pattern.new do |st|
      span = st.span
      cycle = R.sam(span.begin)
      nxt = cycle + 1
      reflect = ->(s) { TimeSpan.new(cycle + (nxt - s.end), cycle + (nxt - s.begin)) }
      pat.query(st.set_span(reflect.call(span))).map { |h| h.with_span(&reflect) }
    end.split_queries
  end

  register(:revv) do |pat|
    neg = ->(s) { TimeSpan.new(-s.end, -s.begin) }
    pat.with_query_span(&neg).with_hap_span(&neg)
  end

  register(%i[press_by pressBy]) { |r, pat| pat.fmap { Plink.pure(it)._compress(r, 1) }.squeeze_join }
  register(:press) { |pat| pat._press_by(Rational(1, 2)) }

  register(:palindrome, preserve_steps: true) { |pat| pat._last_of(2, :rev) }

  register(%i[echo_with echoWith stut_with stutWith]) do |times, time, f, pat|
    f = Plink.to_fn_n(f)
    Plink.stack(*(0...times.to_i).map { |i| f.call(pat._late(R.to_r(time) * i), i) })
  end

  register(%i[apply_n applyN]) do |n, f, pat|
    f = Plink.to_fn(f)
    n.to_i.times.reduce(pat) { |acc, _| f.call(acc) }
  end

  register(:ply) do |factor, pat|
    factor = Plink.factor(factor, :ply)
    pat.fmap { Plink.pure(it)._fast(factor) }.squeeze_join.set_steps(pat.steps && (pat.steps * R.to_r(factor)))
  end

  register(%i[ply_with plyWith]) do |factor, f, pat|
    factor = factor.to_i
    f = Plink.to_fn(f)
    pat.fmap do |x|
      Plink.slowcat(*(0...factor).map { |i| i.times.reduce(Plink.pure(x)) { |acc, _| f.call(acc) } })._fast(factor)
    end.squeeze_join.set_steps(pat.steps && (pat.steps * factor))
  end

  iter = lambda do |times, pat, back|
    times = times.to_i
    Plink.slowcat(*(0...times).map { |i| back ? pat._late(Rational(i, times)) : pat._early(Rational(i, times)) })
  end
  register(:iter, preserve_steps: true) { |times, pat| iter.call(times, pat, false) }
  register(%i[iter_back iterBack iterback], preserve_steps: true) { |times, pat| iter.call(times, pat, true) }

  register(%i[repeat_cycles repeatCycles], preserve_steps: true) do |n, pat|
    n = R.to_r(n)
    Pattern.new do |st|
      cycle = R.sam(st.span.begin)
      delta = cycle - R.sam(cycle / n)
      pat.query(st.with_span { |sp| sp.with_time { it - delta } })
         .map { |h| h.with_span { |sp| sp.with_time { it + delta } } }
    end.split_queries
  end

  chunk = lambda do |n, f, pat, back, fast|
    n = n.to_i
    binary = Plink.fastcat(true, *Array.new(n - 1, false))
    binary = iter.call(n, binary, !back)
    pat = pat._repeat_cycles(n) unless fast
    pat.when(binary, f)
  end
  register(%i[chunk slow_chunk slowchunk], preserve_steps: true) { |n, f, pat| chunk.call(n, f, pat, false, false) }
  register(%i[chunk_back chunkBack chunkback], preserve_steps: true) { |n, f, pat| chunk.call(n, f, pat, true, false) }
  register(%i[fast_chunk fastChunk fastchunk], preserve_steps: true) { |n, f, pat| chunk.call(n, f, pat, false, true) }

  register(:bypass, preserve_steps: true) { |on, pat| Plink.truthy?(on) && on != "0" ? Plink.silence : pat }

  register(%i[ribbon rib]) { |offset, cycles, pat| pat.early(offset).restart(Plink.pure(1).slow(cycles)) }

  register(:filter_when) { |test, pat| pat.filter_haps { |h| test.call(h.whole.begin) } }

  # within(a, b, f): f applied to the part of each cycle from a up to (not
  # including) b. As in Tidal, f gets the whole pattern and its result is
  # cut to the window, so within(0, 0.5, fast(2)) plays double time in
  # the first half only.
  register(:within) do |a, b, f, pat|
    inside = Plink.within_test(a, b)
    Plink.stack(Plink.to_fn(f).call(pat)._filter_when(inside), pat._filter_when(->(t) { !inside.call(t) }))
  end

  # Tidal's within': f sees the window zoomed out to a whole cycle, and
  # its result is squeezed back in, so within_(0, 0.5, fast(2)) plays the
  # first half twice over in that half.
  register(:within_) do |a, b, f, pat|
    inside = Plink.within_test(a, b)
    zoomed = Plink.reify(Plink.to_fn(f).call(pat._zoom(a, b)))._compress(a, b)
    Plink.stack(zoomed._filter_when(inside), pat._filter_when(->(t) { !inside.call(t) }))
  end

  # Strudel's within: the events starting from a up to and including b
  # are picked out and given to f, and f's result isn't cut back, so
  # within_split(0, 0.5, fast(2)) spreads the sped-up events over the cycle.
  register(:within_split) do |a, b, f, pat|
    a = R.to_r(a)
    b = R.to_r(b)
    inside = ->(t) { (p = R.cycle_pos(t)) >= a && p <= b }
    Plink.stack(Plink.to_fn(f).call(pat._filter_when(inside)), pat._filter_when(->(t) { !inside.call(t) }))
  end

  class << self
    # Whether time t falls in [a, b) of its cycle.
    def within_test(a, b)
      a = R.to_r(a)
      b = R.to_r(b)
      ->(t) { (p = R.cycle_pos(t)) >= a && p < b }
    end
  end

  register(:beat) do |t, div, pat|
    div = R.to_r(div)
    t = R.to_r(t) % div
    pat.fmap { Plink.pure(it)._compress(t / div, (t + 1) / div) }.inner_join
  end

  register(:superimpose, patternify: false) { |f, pat| Plink.stack(pat, Plink.to_fn(f).call(pat)) }

  register(:swing_by) do |amount, n, pat|
    amount = R.to_r(amount)
    pat.inside(n, Plink.late(Plink.fastcat(0, amount / 2)))
  end
  register(:swing) { |n, pat| pat.swing_by(Rational(1, 3), n) }

  register(:inhabit, patternify: false) do |lookup, pat|
    pat.fmap do |k|
      Plink.reify(lookup.pure_value.fetch(k.is_a?(String) ? k.to_sym : k) do
        lookup.pure_value[k.to_s]
      end)
    end
       .squeeze_join
  end

  class Pattern
    def tag(t) = with_context { |c| c.merge(tags: (c[:tags] || []) + [t]) }

    def collect
      with_haps do |haps, _|
        haps.group_by { [it.whole, it.part] }.map { |(w, p), hs| Hap.new(w, p, hs) }
      end
    end

    def hush = Plink.silence
  end

  register(%i[arp_with arpWith]) do |f, pat|
    pat.collect.fmap { Plink.reify(f.call(it)) }.inner_join
       .with_hap { |h| Hap.new(h.whole, h.part, h.value.value, h.combine_context(h.value)) }
  end

  # Tidal's arpeggio modes, from Sound.Tidal.UI's _arp.
  ARP_MODES = lambda do
    converge = lambda { |xs|
      if xs.empty?
        []
      else
        [xs.first, *(xs.size > 1 ? [xs.last, *converge.call(xs[1..-2])] : [])]
      end
    }
    pinkyup = ->(xs) { xs[0..-2].flat_map { [it, xs.last] } }
    thumbup = ->(xs) { xs.drop(1).flat_map { [xs.first, it] } }
    {
      "up" => ->(xs) { xs },
      "down" => lambda(&:reverse),
      "updown" => ->(xs) { xs[0..-2] + xs.reverse[0..-2] },
      "downup" => ->(xs) { xs.reverse[0..-2] + xs[0..-2] },
      "up&down" => ->(xs) { xs + xs.reverse },
      "down&up" => ->(xs) { xs.reverse + xs },
      "converge" => converge,
      "diverge" => ->(xs) { converge.call(xs).reverse },
      "disconverge" => ->(xs) { converge.call(xs) + converge.call(xs).reverse.drop(1) },
      "pinkyup" => pinkyup,
      "pinkyupdown" => ->(xs) { pinkyup.call(xs)[0..-2] + pinkyup.call(xs).reverse[0..-2] },
      "thumbup" => thumbup,
      "thumbupdown" => ->(xs) { thumbup.call(xs)[0..-2] + thumbup.call(xs).reverse[0..-2] }
    }.freeze
  end.call

  # arp("0 2 1") picks each chord's notes by index (Strudel); arp("<up
  # diverge>") plays them in one of Tidal's orders, spread over the chord.
  register(:arp, patternify: false) do |modes, pat|
    pat.arp_with(lambda do |haps|
      # Each mode event carries its own span, so an index's note lands on it.
      modes.with_hap { |h| Hap.new(h.whole, h.part, [h.value, h.whole], h.context) }.fmap do |m, mw|
        if m.is_a?(String) || m.is_a?(Symbol)
          order = ARP_MODES.fetch(m.to_s) do
            Plink.warn_once([:arp, m], "arp: unknown mode #{m.inspect}, playing \"up\"")
            ARP_MODES["up"]
          end
          notes = order.call(haps)
          span = haps.first.whole
        else
          notes = [haps[m.to_i % haps.size]]
          span = mw
        end
        next Plink.silence if notes.empty? || span.nil?

        b = span.begin - span.begin.floor
        Plink.fastcat(*notes.map { Plink.pure(it) })._compress(b, b + (span.end - span.begin))
      end.inner_join
    end)
  end

  class << self
    # Like to_fn, but the callable also receives an index.
    def to_fn_n(f)
      case f
      when Symbol then ->(pat, _i) { pat.public_send(f) }
      else
        ->(pat, i) { reify(f.arity == 1 ? f.call(pat) : f.call(pat, i)) }
      end
    end
  end
end
