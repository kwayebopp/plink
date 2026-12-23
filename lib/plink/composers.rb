# frozen_string_literal: true

# This file is part of Plink, a Ruby port of the Strudel / TidalCycles pattern language.
# Ported from Strudel <https://codeberg.org/uzu/strudel> (packages/pattern), (C) Strudel contributors,
# and TidalCycles <https://codeberg.org/uzu/tidal>, (C) Tidal contributors.
#
# Plink is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

require "logger"

module Plink
  class << self
    def logger
      @logger ||= Logger.new($stderr, level: Logger::WARN).tap do |l|
        l.formatter = proc { |sev, _, _, msg| "plink: #{sev == 'WARN' ? 'warning' : sev.downcase}: #{msg}\n" }
      end
    end
    attr_writer :logger

    # Warns about a likely mistake once, however often the pattern is
    # queried. The REPL clears the list whenever a slot gets a new pattern.
    def warn_once(key, message)
      @warned_lock ||= Mutex.new
      first = @warned_lock.synchronize { (@warned ||= Set.new).add?(key) }
      return unless first

      logger.warn(message)
      notify(:warning, nil, message)
    end

    def reset_warnings = @warned_lock&.synchronize { @warned&.clear }

    def log_error(err, where = nil)
      logger.error("#{"[#{where}] " if where}#{err.class}: #{err.message}")
      notify(:error, nil, "#{err.class}: #{err.message}")
    end

    # Calls the block with each problem that shows up while playing, as
    # { event:, slot:, message: }: a slot that "failed" or "stopped", a
    # "warning" or an "error". It runs on the scheduler thread, so it must
    # be quick. Returns the handler, for #off_event.
    def on_event(&handler)
      @event_handlers = [*@event_handlers, handler]
      handler
    end

    def off_event(handler) = @event_handlers = [*@event_handlers] - [handler]

    # A failed `once` has no slot of its own, so its slot is nil, as in Ebb.
    def notify(event, slot, message)
      @event_handlers&.each { it.call({ event: event.to_s, slot: slot_name(slot), message: }) }
    end

    def slot_name(id) = (id.to_s unless id.nil? || id.to_s.start_with?("once_"))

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
    def stack(*others) = Plink.stack(self, *others)
    def slowcat(*others) = Plink.slowcat(self, *others)
    def fastcat(*others) = Plink.fastcat(self, *others)
    alias cat slowcat
    alias seq fastcat
    alias sequence fastcat
    def layer(*funcs) = Plink.layer(*funcs, self)
  end

  module DSL
    def stack(*pats) = Plink.stack(*pats)
    def slowcat(*pats) = Plink.slowcat(*pats)
    def fastcat(*pats) = Plink.fastcat(*pats)
    def slowcat_prime(*pats) = Plink.slowcat_prime(*pats)
    def layer(*) = Plink.layer(*)
    alias cat slowcat
    alias seq fastcat
    alias sequence fastcat
    alias polyrhythm stack
    alias pr stack
  end
end
