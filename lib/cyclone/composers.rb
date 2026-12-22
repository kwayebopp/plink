# frozen_string_literal: true

# This file is part of Cyclone, a Ruby port of the Strudel / TidalCycles pattern language.
# Ported from Strudel <https://codeberg.org/uzu/strudel> (packages/pattern), (C) Strudel contributors,
# and TidalCycles <https://codeberg.org/uzu/tidal>, (C) Tidal contributors.
#
# Cyclone is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

require "logger"

module Cyclone
  class << self
    def logger = (@logger ||= Logger.new($stderr, progname: "cyclone", level: Logger::WARN))
    attr_writer :logger

    def log_error(err, where = nil)
      logger.error("#{"[#{where}] " if where}#{err.class}: #{err.message}")
    end

    # Plays patterns at the same time.
    def stack(*pats)
      pats = pats.map { reify(it) }
      Pattern.new(Time.lcm(*pats.map(&:steps))) do |st|
        pats.flat_map do |pat|
          if st.controls[:propagate_exceptions]
            pat.query(st)
          else
            begin
              pat.query(st)
            rescue StandardError => e
              log_error(e, "stack")
              []
            end
          end
        end
      end
    end

    # Concatenates patterns, one per cycle.
    def slowcat(*pats)
      pats = pats.map { reify(it) }
      return silence if pats.empty?
      return pats.first if pats.size == 1

      n = pats.size
      Pattern.new do |st|
        span = st.span
        pat = pats[span.begin.floor % n]
        offset = span.begin.floor - (span.begin / n).floor
        pat.with_hap_time { it + offset }.query(st.set_span(span.with_time { it - offset }))
      end.split_queries.set_steps(Time.lcm(*pats.map(&:steps)))
    end

    # Like slowcat, but each pattern keeps its own cycle (no catch-up).
    def slowcat_prime(*pats)
      pats = pats.map { reify(it) }
      return silence if pats.empty?

      Pattern.new { |st| pats[st.span.begin.floor % pats.size].query(st) }.split_queries
    end

    # Concatenates patterns, all squashed into one cycle.
    def fastcat(*pats)
      return silence if pats.empty?

      result = slowcat(*pats)
      return result if pats.size == 1

      result._fast(pats.size).set_steps(pats.size)
    end

    # Patterns of lists: sequences a list of patterns into a pattern of arrays.
    def sequence_p(pats)
      pats.reduce(pure([])) { |acc, pat| acc.bind { |list| reify(pat).fmap { list + [it] } } }
    end

    # Like stack, applying each function to the pattern.
    def layer(*funcs, pat) = stack(*funcs.map { to_fn(it).call(reify(pat)) })

    # A pattern of arrays (one per combination of simultaneous values).
    def parray(*pats)
      pats.map { reify(it) }.reduce(pure([])) { |acc, p| acc.fmap { |l| ->(v) { l + [v] } }.app_both(p) }
    end
  end

  class Pattern
    def stack(*others) = Cyclone.stack(self, *others)
    def slowcat(*others) = Cyclone.slowcat(self, *others)
    def fastcat(*others) = Cyclone.fastcat(self, *others)
    alias cat slowcat
    alias seq fastcat
    alias sequence fastcat
    def layer(*funcs) = Cyclone.layer(*funcs, self)
  end

  module DSL
    def stack(*pats) = Cyclone.stack(*pats)
    def slowcat(*pats) = Cyclone.slowcat(*pats)
    def fastcat(*pats) = Cyclone.fastcat(*pats)
    def slowcat_prime(*pats) = Cyclone.slowcat_prime(*pats)
    def layer(*) = Cyclone.layer(*)
    alias cat slowcat
    alias seq fastcat
    alias sequence fastcat
    alias polyrhythm stack
    alias pr stack
  end
end
