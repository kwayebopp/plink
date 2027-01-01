# frozen_string_literal: true

# This file is part of Plink, a Ruby port of the Strudel / TidalCycles pattern language.
# Ported from Strudel <https://codeberg.org/uzu/strudel> (packages/pattern), (C) Strudel contributors,
# and TidalCycles <https://codeberg.org/uzu/tidal>, (C) Tidal contributors.
#
# Plink is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

module Plink
  # A native clock: maps cycles to monotonic time at a given cps.
  # Anything responding to #now, #cycle_at, #time_at and #cps= can replace it
  # (e.g. an Ableton Link clock).
  class Clock
    attr_reader :cps

    def initialize(cps: 0.5)
      @cps = cps.to_f
      @origin_time = now
      @origin_cycle = 0.0
    end

    def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    def cycle_at(t) = @origin_cycle + ((t - @origin_time) * @cps)
    def time_at(cycle) = @origin_time + ((cycle - @origin_cycle) / @cps)
    def cycle = cycle_at(now)

    # Changes tempo without jumping the cycle position.
    def cps=(value)
      t = now
      @origin_cycle = cycle_at(t)
      @origin_time = t
      @cps = value.to_f
    end

    def reset_cycles(to = 0)
      @origin_time = now
      @origin_cycle = to.to_f
    end
  end

  # Queries the playing patterns ahead of time and hands each onset to an
  # output (e.g. SuperDirt), with its exact (wall clock) time.
  class Scheduler
    # +history+ holds the slot's earlier patterns, newest last. If the current
    # pattern raises while playing, the slot goes back to the previous one.
    Slot = Struct.new(:pattern, :history, :muted)
    HISTORY = 8

    # What a pattern can raise while being queried. Beyond StandardError:
    # deep recursion (SystemStackError), NotImplementedError and other
    # ScriptErrors, and exit (SystemExit, which would otherwise quit the
    # whole session). These must never kill the scheduler thread.
    QUERY_ERRORS = [StandardError, ScriptError, SystemStackError, SystemExit].freeze

    # How long #set's check may take before the line is refused.
    CHECK_TIMEOUT = 1.0

    # A pattern failed its check in #set. A StandardError whatever the
    # pattern raised, so callers can rescue it normally; #cause holds the
    # original.
    class PatternError < StandardError; end

    attr_reader :clock, :slots, :outputs
    attr_accessor :interval, :lookahead, :latency

    def initialize(clock: Clock.new, interval: 0.05, lookahead: 0.1, latency: 0.2, outputs: [])
      @clock = clock
      @interval = interval
      @lookahead = lookahead
      @latency = latency
      @outputs = outputs
      @slots = {}
      @lock = Mutex.new
      @thread = nil
      @last_cycle = nil
      @solo = []
      @hushed = nil
      @strips = {}
      @watchers = []
    end

    def cps = @clock.cps

    def cps=(value)
      @lock.synchronize { @clock.cps = value }
    end

    # Sets the pattern for slot +id+. Returns the pattern. Raises if the
    # pattern fails when queried, so the old one keeps playing. The old
    # pattern is kept in the slot's history, to fall back on if the new one
    # fails later while playing.
    def set(id, pattern)
      pattern = Plink.reify(pattern)
      check(pattern)
      changing do
        slot = (@slots[id] ||= Slot.new(nil, []))
        if slot.pattern
          slot.history.push(slot.pattern)
          slot.history.shift while slot.history.size > HISTORY
        end
        slot.pattern = pattern
      end
      pattern
    end

    def remove(id) = changing { @slots.delete(id) }

    # Silences every slot. The slots (with their history) and solo are kept,
    # for #unhush. Hushing again while silent keeps the first snapshot.
    def hush
      changing do
        @hushed = { slots: @slots.dup, solo: @solo.dup } unless @slots.empty? && @hushed
        @slots.clear
        @solo.clear
      end
    end

    # Brings back what the last #hush silenced. A slot played since then
    # keeps its new pattern; solo comes back only if none is set now.
    # Returns false when there's nothing to restore.
    def unhush
      changing do
        return false unless @hushed

        @hushed[:slots].each { |id, slot| @slots[id] ||= slot }
        @solo = @hushed[:solo] if @solo.empty?
        @hushed = nil
        true
      end
    end

    def mute(*ids) = changing { ids.each { @slots[it]&.muted = true } }
    def unmute(*ids) = changing { ids.each { @slots[it]&.muted = false } }
    def solo(*ids) = changing { @solo |= ids }
    def unsolo(*ids) = changing { ids.empty? ? @solo.clear : @solo -= ids }
    # Solo these slots and no others.
    def solo_only(*ids) = changing { @solo = ids }

    # Changes the given settings of a slot's mixer strip, after going back to
    # the defaults with +reset+. Returns the strip. It belongs to the slot's
    # name, so it can be set before the slot plays, and only #mix changes it.
    def mix(id, reset: false, **settings)
      settings = Mixer.check(settings)
      name = id.to_s
      return @lock.synchronize { strip(name) } if settings.empty? && !reset

      changing { @strips[name] = (reset ? Mixer::DEFAULTS : strip(name)).merge(settings).freeze }
    end

    # What a mixer shows: every slot with a pattern, and its strip. First d1,
    # d2 and so on, then the other names.
    def mixer
      slots = @lock.synchronize do
        @slots.filter_map do |id, slot|
          name = Plink.slot_name(id) or next
          { slot: name, muted: slot.muted ? true : false, solo: @solo.include?(id), **strip(name) }
        end
      end
      slots.sort_by do |strip|
        number = strip[:slot][/\Ad(\d+)\z/, 1]
        [number ? 0 : 1, number.to_i, strip[:slot]]
      end
    end

    # Calls the block after each change that #mixer may show, on the thread
    # that made it. Returns the handler, for #unwatch.
    def watch(&handler)
      @watchers += [handler]
      handler
    end

    def unwatch(handler) = @watchers -= [handler]

    def playing? = !@thread.nil?

    def start
      return self if @thread

      @last_cycle = nil
      @thread = Thread.new do
        Thread.current.name = "plink-scheduler"
        loop do
          started = @clock.now
          begin
            tick(started)
          rescue *QUERY_ERRORS => e
            Plink.log_error(e, "scheduler")
          end
          sleep([@interval - (@clock.now - started), 0.001].max)
        end
      end
      self
    end

    def stop
      @thread&.kill
      @thread = nil
      self
    end

    # One scheduling step: queries [last, now + lookahead) and sends events.
    # +now+ is monotonic time.
    def tick(now = @clock.now)
      to = @clock.cycle_at(now + @lookahead)
      from = skip_if_behind(@last_cycle, now) || @clock.cycle_at(now)
      @last_cycle = to
      return if to <= from

      wall_offset = ::Time.now.to_f - @clock.now
      active = @lock.synchronize do
        @slots.select { |id, s| !s.muted && (@solo.empty? || @solo.include?(id)) }
              .map { |id, s| [id, s, strip(Plink.slot_name(id))] }
      end
      active.each do |id, slot, strip|
        haps = query_slot(id, slot, from, to)
        haps.each do |hap|
          next unless hap.onset?

          value = Mixer.apply(strip, hap.value)
          next if value.nil? && !hap.value.nil?

          hap = hap.set_value(value) unless value.equal?(hap.value)
          onset = hap.whole.begin
          event = Event.new(
            id: id, hap: hap, cycle: onset.to_f, cps: @clock.cps,
            delta: (hap.duration / @clock.cps).to_f,
            time: @clock.time_at(onset.to_f) + wall_offset + @latency
          )
          @outputs.each { it.call(event) }
        end
      end
    end

    Event = Struct.new(:id, :hap, :cycle, :cps, :delta, :time, keyword_init: true) do # rubocop:disable Lint/StructNewOverride
      def value = hap.value
    end

    private

    # For use inside @lock. `once` (no name) has no strip.
    def strip(name) = @strips.fetch(name, Mixer::DEFAULTS)

    # Runs the block inside @lock, then tells the watchers outside it.
    def changing(&)
      result = @lock.synchronize(&)
      @watchers.each(&:call)
      result
    end

    # The slot's haps for [from, to). If its pattern raises, the slot goes
    # back to its previous pattern and plays that for the same span (no gap,
    # and nothing of the failed query was sent). Other slots are untouched.
    # With no earlier pattern left, the slot stops.
    def query_slot(id, slot, from, to)
      pattern = slot.pattern
      pattern.query_span(rational(from), rational(to), propagate_exceptions: true)
    rescue *QUERY_ERRORS => e
      fell_back = @lock.synchronize do
        # If the slot got a new pattern meanwhile, play that one instead.
        next :replaced unless slot.pattern.equal?(pattern)

        slot.pattern = slot.history.pop
        @slots.delete(id) if slot.pattern.nil? && @slots[id].equal?(slot)
        !slot.pattern.nil?
      end
      what = "#{e.class}: #{e.message}"
      problem(:failed, id, "#{what}; back to its previous pattern") if fell_back == true
      unless fell_back
        @watchers.each(&:call)
        problem(:stopped, id, what)
        return []
      end

      retry
    end

    def problem(event, id, message)
      Plink.logger.error("#{id} #{event}: #{message}")
      Plink.notify(event, id, message)
    end

    # After a stall (laptop sleep, a slow pattern, GC) the span since the
    # last tick would all be sent at once, timestamped in the past, and
    # SuperDirt would play it as one late burst. Past this much lag, skip it.
    def skip_if_behind(from, now)
      return from if from.nil?

      lag = now - @clock.time_at(from)
      return from if lag <= [@latency, 2 * @interval].max

      message = format("clock fell behind by %.1f s; skipped the missed events", lag)
      Plink.logger.warn(message)
      Plink.notify(:warning, nil, message)
      nil
    end

    # Fails fast, at eval time, so the slot's old pattern keeps playing. The
    # query runs in a worker thread with a time limit, so a pattern that
    # hangs can't freeze the REPL.
    def check(pattern)
      worker = Thread.new do
        Thread.current.report_on_exception = false
        pattern.query_span(0, 1, propagate_exceptions: true)
        nil
      rescue *QUERY_ERRORS => e
        e
      end
      unless worker.join(CHECK_TIMEOUT)
        worker.kill
        raise PatternError,
              "took longer than #{(CHECK_TIMEOUT * 1000).round} ms to compute cycle 0; is the pattern too heavy?"
      end
      error = worker.value
      return unless error
      raise error if error.is_a?(StandardError)

      raise PatternError, "#{error.class}: #{error.message}"
    end

    # Floats to exact rationals, snapped to a fine grid so spans join exactly.
    def rational(x) = Rational((x * 1_000_000).round, 1_000_000)
  end
end
