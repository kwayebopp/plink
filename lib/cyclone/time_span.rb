# frozen_string_literal: true

# This file is part of Cyclone, a Ruby port of the Strudel / TidalCycles pattern language.
# Ported from Strudel <https://codeberg.org/uzu/strudel> (packages/pattern), (C) Strudel contributors,
# and TidalCycles <https://codeberg.org/uzu/tidal>, (C) Tidal contributors.
#
# Cyclone is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

module Cyclone
  # Helpers for cycle arithmetic on Rationals.
  module Time
    module_function

    def sam(t) = t.floor.to_r
    def next_sam(t) = t.floor.to_r + 1
    def cycle_pos(t) = t - t.floor
    def whole_cycle(t) = TimeSpan.new(sam(t), next_sam(t))

    def to_r(x)
      case x
      when Rational then x
      when Float then x.rationalize(Rational(1, 1_000_000_000))
      when String then x.to_r
      else Rational(x)
      end
    end

    def lcm(*xs)
      xs = xs.compact
      return nil if xs.empty?

      xs.map { to_r(it) }.reduce do |a, b|
        Rational(a.numerator.lcm(b.numerator), a.denominator.gcd(b.denominator))
      end
    end

    def gcd(*xs)
      xs = xs.compact
      return nil if xs.empty?

      xs.map { to_r(it) }.reduce do |a, b|
        Rational(a.numerator.gcd(b.numerator), a.denominator.lcm(b.denominator))
      end
    end
  end

  # A span of time, from +begin+ (inclusive) to +end+ (exclusive), in cycles.
  class TimeSpan
    attr_reader :begin, :end

    def initialize(b, e)
      @begin = Time.to_r(b)
      @end = Time.to_r(e)
      freeze
    end

    def duration = @end - @begin
    def midpoint = @begin + (duration / 2)

    # Splits the span at cycle boundaries.
    def span_cycles
      return [self] if @begin == @end

      spans = []
      b = @begin
      end_sam = Time.sam(@end)
      while @end > b
        if Time.sam(b) == end_sam
          spans << TimeSpan.new(b, @end)
          break
        end
        nb = Time.next_sam(b)
        spans << TimeSpan.new(b, nb)
        b = nb
      end
      spans
    end

    # Shifts the span to one of equal duration that starts within cycle zero.
    def cycle_arc
      b = Time.cycle_pos(@begin)
      TimeSpan.new(b, b + duration)
    end

    def with_time = TimeSpan.new(yield(@begin), yield(@end))
    def with_end = TimeSpan.new(@begin, yield(@end))

    def with_cycle
      sam = Time.sam(@begin)
      TimeSpan.new(sam + yield(@begin - sam), sam + yield(@end - sam))
    end

    # Intersection with +other+, or nil if they don't intersect.
    def intersection(other)
      b = [@begin, other.begin].max
      e = [@end, other.end].min
      return nil if b > e

      if b == e
        return nil if b == @end && @begin < @end
        return nil if b == other.end && other.begin < other.end
      end
      TimeSpan.new(b, e)
    end

    def intersection!(other)
      intersection(other) or raise ArgumentError, "TimeSpans do not intersect"
    end

    def ==(other) = other.is_a?(TimeSpan) && @begin == other.begin && @end == other.end
    alias eql? ==
    def hash = [@begin, @end].hash

    def to_s = "#{Time.show(@begin)} → #{Time.show(@end)}"
    alias inspect to_s
  end

  module Time
    module_function

    def show(r)
      r = to_r(r)
      r.denominator == 1 ? r.numerator.to_s : "#{r.numerator}/#{r.denominator}"
    end
  end
end
