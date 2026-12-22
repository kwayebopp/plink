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
    # A pattern with no events, taking up +steps+ steps.
    def gap(steps = 1) = Pattern.new(steps) { |_| [] }

    def silence = (@silence ||= gap(1))
    def nothing = gap(0)

    # A pattern that repeats +value+ once per cycle.
    def pure(value)
      Pattern.new(1) do |st|
        st.span.span_cycles.map { |sp| Hap.new(Time.whole_cycle(sp.begin), sp, value) }
      end._set_pure(value)
    end

    # A continuous pattern with the same value everywhere.
    def steady(value) = Pattern.new { |st| [Hap.new(nil, st.span, value)] }

    # The parser used to turn strings into patterns (mini-notation).
    attr_accessor :string_parser

    # Turns anything into a pattern: patterns are returned as-is, strings
    # are parsed as mini-notation, arrays become sequences, anything
    # else becomes a pure value.
    def reify(thing)
      case thing
      when Pattern then thing
      when String then string_parser ? string_parser.call(thing) : pure(thing)
      when Array then fastcat(*thing)
      when Range then fastcat(*thing.to_a)
      else pure(thing)
      end
    end

    # Like reify, but arrays/hashes stay as pure values (function arguments).
    def reify_arg(thing)
      case thing
      when Array, Hash then pure(thing)
      else reify(thing)
      end
    end

    def callable?(x) = x.is_a?(Symbol) || x.respond_to?(:call)

    # Tidal-style truthiness: nil, false and 0 are false.
    def truthy?(v) = !(v.nil? || v == false || v == 0)

    # Converts a function-ish argument (Proc, Method, Symbol, Pattern-returning
    # lambda) to a callable taking and returning a pattern.
    def to_fn(f)
      case f
      when Symbol then ->(pat) { pat.public_send(f) }
      when Pattern
        return to_fn(f.pure_value) if f.pure? && callable?(f.pure_value)

        ->(_) { f }
      when nil then ->(pat) { pat }
      else ->(pat) { Cyclone.reify(f.call(pat)) }
      end
    end
  end

  module DSL
    def pure(value) = Cyclone.pure(value)
    def steady(value) = Cyclone.steady(value)
    def silence = Cyclone.silence
    def gap(steps = 1) = Cyclone.gap(steps)
    def nothing = Cyclone.nothing
    def reify(thing) = Cyclone.reify(thing)
    alias atom pure
  end
end
