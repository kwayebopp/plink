# frozen_string_literal: true

# This file is part of Cyclone, a Ruby port of the Strudel / TidalCycles pattern language.
# Ported from Strudel <https://codeberg.org/uzu/strudel> (packages/pattern), (C) Strudel contributors,
# and TidalCycles <https://codeberg.org/uzu/tidal>, (C) Tidal contributors.
#
# Cyclone is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

module Cyclone
  # An event ("happening"). +part+ is the fragment being returned by a query,
  # +whole+ is the full timespan of the event (nil for continuous/analog haps).
  class Hap
    attr_reader :whole, :part, :value, :context

    EMPTY = {}.freeze

    def initialize(whole, part, value, context = EMPTY)
      @whole = whole
      @part = part
      @value = value
      @context = context
      freeze
    end

    def whole_or_part = @whole || @part
    def onset? = !@whole.nil? && @whole.begin == @part.begin
    alias has_onset? onset?
    def discrete? = !@whole.nil?

    def duration
      d = @value.is_a?(Hash) && @value[:duration] ? Time.to_r(@value[:duration]) : @whole.duration
      clip = @value.is_a?(Hash) && @value[:clip]
      clip ? d * Time.to_r(clip) : d
    end

    def end_clipped = @whole.begin + duration

    def with_span
      Hap.new(@whole && yield(@whole), yield(@part), @value, @context)
    end

    def with_value = Hap.new(@whole, @part, yield(@value), @context)
    def set_value(v) = Hap.new(@whole, @part, v, @context)
    def set_context(c) = Hap.new(@whole, @part, @value, c)
    def with_context = Hap.new(@whole, @part, @value, yield(@context))

    def combine_context(other)
      a = @context
      b = other.context
      return a if b.empty?
      return b if a.empty?

      locs = (a[:locations] || []) + (b[:locations] || [])
      a.merge(b).merge(locations: locs)
    end

    def span_equals?(other) = @whole == other.whole

    def ==(other)
      other.is_a?(Hap) && @whole == other.whole && @part == other.part && @value == other.value
    end
    alias eql? ==
    def hash = [@whole, @part, @value].hash

    def to_s
      spans =
        if @whole.nil?
          "~#{@part}"
        else
          s = +""
          s << "#{Time.show(@whole.begin)} ⇜ " unless @whole.begin == @part.begin
          is_whole = @whole == @part
          s << (is_whole ? @part.to_s : "(#{@part})")
          s << " ⇝ #{Time.show(@whole.end)}" unless @whole.end == @part.end
          s
        end
      "[ #{spans} | #{Cyclone.show_value(@value)} ]"
    end
    alias inspect to_s
  end

  def self.show_value(v)
    case v
    when Hash then v.map { |k, x| "#{k}:#{show_value(x)}" }.join(" ")
    when Rational then Time.show(v)
    else v.inspect
    end
  end
end
