# frozen_string_literal: true

# This file is part of Cyclone, a Ruby port of the Strudel / TidalCycles pattern language.
# Ported from Strudel <https://codeberg.org/uzu/strudel> (packages/pattern), (C) Strudel contributors,
# and TidalCycles <https://codeberg.org/uzu/tidal>, (C) Tidal contributors.
#
# Cyclone is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

module Cyclone
  class << self
    # Registers a stepwise function: its patterned arguments are joined
    # with step_join, so the result keeps a sensible step count.
    def step_register(names, **, &) = register(names, join: :step_join, **, &)

    # Concatenates patterns, each taking up time proportional to its steps.
    # Arguments are patterns, or [steps, pattern] pairs.
    def stepcat(*timepats)
      return nothing if timepats.empty?

      timepats = timepats.map do |x|
        if x.is_a?(Array) && x.size == 2 && x[0].is_a?(Numeric)
          [Time.to_r(x[0]), x[1]]
        else
          p = reify(x)
          [p.steps || Rational(1), p]
        end
      end

      if timepats.size == 1
        t, p = timepats.first
        return reify(p).with_steps { t }.tap { it.set_steps(t) }
      end

      total = timepats.sum(Rational(0)) { it[0] }
      b = Rational(0)
      pats = timepats.filter_map do |t, p|
        next if t.zero?

        e = b + t
        r = reify(p)._compress(b / total, e / total)
        b = e
        r
      end
      stack(*pats).set_steps(total)
    end
    alias timecat stepcat

    # [cycles, pattern] pairs, played one after the other.
    def arrange(*sections)
      total = sections.sum { it[0] }
      stepcat(*sections.map { |c, sec| [c, reify(sec)._fast(c)] })._slow(total)
    end

    # Aligns patterns by step, so `polymeter("a b c", "d e")` repeats each
    # step-wise over lcm(3, 2) = 6 steps.
    def polymeter(*args)
      return polymeter_lists(0, *args) if args.first.is_a?(Array) && !args.first.empty? && !args.first[0].is_a?(Numeric)

      pats = args.map { reify(it) }.select(&:steps?)
      return silence if pats.empty?

      steps = Time.lcm(*pats.map(&:steps))
      return nothing if steps.zero?

      stack(*pats.map { it._pace(steps) }).set_steps(steps)
    end
    alias pm polymeter

    # Polymeter over lists, with +steps+ steps per cycle (0 = first list's).
    def polymeter_steps(steps, *lists) = polymeter_lists(steps, *lists)

    def stepalt(*groups)
      groups = groups.map { it.is_a?(Array) ? it.map { |x| reify(x) } : [reify(it)] }
      cycles = Time.lcm(*groups.map { Rational(it.size) }).to_i
      result = (0...cycles).flat_map { |c| groups.map { |g| g.empty? ? silence : g[c % g.size] } }
      result = result.select { it.steps? && it.steps.positive? }
      steps = result.sum(Rational(0), &:steps)
      stepcat(*result).set_steps(steps)
    end

    %i[left right center].each do |align|
      define_method(:"stack_#{align}") do |*pats|
        pats = pats.map { reify(it) }
        return silence if pats.empty?
        return pats.first if pats.size == 1

        steps = pats.map(&:steps).max
        stack(*pats.map do |p|
          next p if p.steps == steps

          g = steps - p.steps
          case align
          when :left then stepcat(p, gap(g))
          when :right then stepcat(gap(g), p)
          else stepcat(gap(g / 2), p, gap(g / 2))
          end
        end)
      end
    end
    alias stack_centre stack_center

    private

    def polymeter_lists(steps, *lists)
      seqs = lists.map { |x| x.is_a?(Array) ? [fastcat(*x), x.size] : [reify(x), 1] }
      return silence if seqs.empty?

      steps = seqs.first[1] if steps.zero?
      stack(*seqs.reject { it[1].zero? }.map { |p, n| n == steps ? p : p._fast(Rational(steps, n)) })
    end
  end

  class Pattern
    def step_join
      pp = self
      first = Cyclone.stepcat(*Cyclone.send(:retime, Cyclone.send(:slices, pp.query_span(0, 1)))).steps
      Pattern.new(first) do |st|
        haps = pp._early(Time.sam(st.span.begin)).query(st.set_span(TimeSpan.new(0, 1)))
        Cyclone.stepcat(*Cyclone.send(:retime, Cyclone.send(:slices, haps))).query(st)
      end
    end

    def step_bind(&) = fmap(&).step_join
  end

  class << self
    private

    def slices(haps)
      points = ([Rational(0), Rational(1)] + haps.flat_map { [it.part.begin, it.part.end] }).uniq.sort
      points.each_cons(2).map do |b, e|
        span = TimeSpan.new(b, e)
        inner = haps.filter_map do |h|
          sub = span.intersection(h.part)
          next unless sub

          h.value.with_hap { |x| x.set_context(x.combine_context(h)) }
        end
        [e - b, stack(*inner)]
      end
    end

    def retime(timed)
      with = timed.select { |_, p| p.steps? }
      perc = with.sum(Rational(0)) { it[0] }
      total = perc.zero? ? nil : with.sum(Rational(0)) { it[1].steps } / perc
      timed.map do |dur, p|
        if p.steps?
          [p.steps, p]
        else
          [total ? dur * total : dur, p]
        end
      end
    end
  end

  register(:pace) do |target, pat|
    next pat unless pat.steps?
    next Cyclone.nothing if pat.steps.zero?

    target = Time.to_r(target)
    pat._fast(target / pat.steps).set_steps(target)
  end

  step_register(%i[stepearly step_early]) { |t, pat| pat.steps ? pat._early(Time.to_r(t) / pat.steps) : pat }
  step_register(%i[steplate step_late]) { |t, pat| pat._stepearly(-Time.to_r(t)) }

  step_register(:take) do |i, pat|
    next pat unless pat.steps?
    next Cyclone.nothing if pat.steps <= 0

    i = Time.to_r(i)
    next Cyclone.nothing if i.zero?

    flip = i.negative?
    frac = i.abs / pat.steps
    if frac >= 1 then pat
    elsif flip then pat._zoom(1 - frac, 1)
    else pat._zoom(0, frac)
    end
  end

  step_register(:drop) do |i, pat|
    next pat unless pat.steps?

    i = Time.to_r(i)
    i.negative? ? pat._take(pat.steps + i) : pat._take(-(pat.steps - i))
  end

  step_register(:expand) { |factor, pat| pat.with_steps { it * Time.to_r(factor) } }
  step_register(:contract) { |factor, pat| pat.with_steps { it / Time.to_r(factor) } }
  step_register(:extend) { |factor, pat| pat._fast(factor)._expand(factor) }
  step_register(:replicate) { |factor, pat| pat._repeat_cycles(factor)._fast(factor)._expand(factor) }

  class Pattern
    # `extend` is both Strudel's stepwise function and Ruby's Object#extend.
    alias _cyclone_extend extend
    def extend(*args, &)
      return super if args.all?(Module)

      _cyclone_extend(*args, &)
    end

    def stepcat(*others) = Cyclone.stepcat(self, *others)
    def polymeter(*others) = Cyclone.polymeter(self, *others)
  end

  module DSL
    %i[stepcat timecat arrange polymeter pm polymeter_steps stepalt stack_left stack_right stack_center
       stack_centre].each do |name|
      define_method(name) { |*args| Cyclone.public_send(name, *args) }
    end
  end
end
