# frozen_string_literal: true

# This file is part of Plink, a Ruby port of the Strudel / TidalCycles pattern language.
# Ported from Strudel <https://codeberg.org/uzu/strudel> (packages/pattern), (C) Strudel contributors,
# and TidalCycles <https://codeberg.org/uzu/tidal>, (C) Tidal contributors.
#
# Plink is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

require "plink"

module Plink
  # Live-coding commands. `Plink::REPL.install` extends the top-level
  # object (IRB's `main`) with these and the pattern DSL, without touching
  # Object or Kernel.
  #
  #   d1 s "bd*2 [sn cp]"
  #   d2 s: "hh*8", gain: "0.8 1"
  #   d1 "bd sn".fast(2).s
  #   hush
  module REPL
    class << self
      attr_writer :scheduler

      def scheduler
        @scheduler ||= Scheduler.new(outputs: [SuperDirt.new])
      end

      # Sets up +target+ (default: the top-level object) for live coding.
      def install(target = TOPLEVEL_BINDING.receiver, strings: true)
        target.extend(Commands, DSL) # Commands win (cps, once...)
        StringPatterns.install if strings
        target
      end
    end

    # Pattern methods on String, for "bd sn".fast(2).s — only names String
    # doesn't already have, so existing String behaviour is unchanged.
    module StringPatterns
      def ~@ = Plink.reify(self)
      def pat = Plink.reify(self)

      def self.install
        return if String.include?(self)

        names = Plink.registry.flat_map { |k, v| [k, *v[:aliases]] } + Controls.all.keys +
                Operators::OPS.keys + %i[struct mask every jux superimpose layer stack seq cat]
        names.uniq.each do |name|
          next if String.method_defined?(name) || String.private_method_defined?(name) || method_defined?(name)

          define_method(name) { |*args, &blk| Plink.reify(self).public_send(name, *args, &blk) }
        end
        String.include(self)
      end
    end

    module Commands
      # d1 .. d16: set (or with no argument, get) a pattern slot.
      (1..16).each do |i|
        define_method(:"d#{i}") { |pat = nil, **kw, &blk| d(:"d#{i}", pat, **kw, &blk) }
      end

      # d(:name, pattern): any slot name.
      def d(id, pat = nil, **kw, &blk)
        pat = blk.call if blk
        pat = Plink.ctrl(kw) if pat.nil? && !kw.empty?
        return REPL.scheduler.slots[id]&.pattern if pat.nil?

        Plink.reset_warnings
        REPL.scheduler.set(id, pat)
        REPL.scheduler.start
        REPL.evaluation&.slots&.push(id.to_s)
        Played.new(id, pat)
      rescue StandardError => e
        REPL.report(e, id)
      end

      def hush
        REPL.scheduler.hush
        :hushed
      end

      # Brings back what hush silenced; slots played since keep their new pattern.
      def unhush = REPL.scheduler.unhush ? :unhushed : :nothing

      def mute(*ids) = REPL.scheduler.mute(*ids) && ids
      def unmute(*ids) = REPL.scheduler.unmute(*ids) && ids
      def solo(*ids) = REPL.scheduler.solo(*ids) && ids
      def unsolo(*ids) = REPL.scheduler.unsolo(*ids) && ids

      # A slot's mixer strip: mix :d1, level: 0.8, filter: -0.4, reverb: 0.3, delay: 0.2
      # changes the given settings, mix :d1 shows them, mix :d1, reset: true clears them.
      def mix(id, **)
        REPL.scheduler.mix(id, **)
      rescue Ebb::Error => e
        REPL.report(e)
      end

      def silence_slot(id) = REPL.scheduler.remove(id)

      # cps(0.6) sets, cps gets. bpm assumes 4 beats per cycle.
      def cps(value = nil)
        REPL.scheduler.cps = value if value
        REPL.scheduler.cps
      end

      def bpm(value = nil, beats: 4)
        c = cps(value && (value / 60.0 / beats))
        c && (c * 60 * beats) # nil when Ebb hasn't been told a tempo yet
      end
      alias setcps cps
      alias setbpm bpm

      # Plays the first cycle of +pat+ once, starting now.
      def once(pat = nil, **kw)
        pat = Plink.ctrl(kw) if pat.nil?
        pat = Plink.reify(pat)
        sched = REPL.scheduler
        return sched.once(pat) && :once if sched.respond_to?(:once)

        now = sched.clock.cycle.ceil
        id = :"once_#{now}"
        sched.set(id, pat._late(now).filter_haps { it.whole.begin >= now && it.whole.begin < now + 1 })
        sched.start
        Thread.new do
          sleep((2.0 / sched.cps) + 0.5)
          sched.remove(id)
        end
        :once
      end

      # Plays patterns on an Ebb server from now on: connect "127.0.0.1:6013"
      def connect(address = "127.0.0.1:6013", **)
        Plink.connect(address, **).to_s
      rescue Ebb::Error => e
        REPL.report(e)
      end

      def start = REPL.scheduler.start && :started
      def stop = REPL.scheduler.stop && :stopped
      def slots = REPL.scheduler.slots.keys

      # Registers a pattern function: fn(:wob) { |p| p.lpf(sine.range(300, 3000)) }
      def fn(name, **, &) = Plink.register(name, **, &)

      # Pretty-print the first +cycles+ cycles of a pattern.
      def show(pat, cycles = 1)
        Plink.reify(pat).sort_haps_by_part.first_n_cycles(cycles).each { puts it }
        nil
      end
    end

    # Return value of d1 etc.: shows the pattern compactly in IRB.
    Played = Struct.new(:id, :pattern) do
      def inspect = "#{id} ▶ #{pattern.inspect}"
      alias_method :to_s, :inspect
      # IRB echoes results with pp, not inspect.
      def pretty_print(q) = q.text(inspect)
    end

    # What one evaluation did: the slots it played and the errors it met.
    # d1 reports its own errors and carries on, so there can be several.
    class Evaluation
      attr_reader :slots, :errors

      def initialize
        @slots = []
        @errors = []
      end

      def error(message, slot: nil, error: nil) = @errors << { message:, slot: slot&.to_s, error:, from: caller }
    end

    # Records what the block does (on this thread) in +run+.
    def self.record(run)
      Thread.current.thread_variable_set(:plink_evaluation, run)
      yield
    ensure
      Thread.current.thread_variable_set(:plink_evaluation, nil)
    end

    def self.evaluation = Thread.current.thread_variable_get(:plink_evaluation)

    def self.report(err, id = nil)
      where = id ? "#{id}: " : ""
      plain = [Mini::ParseError, Ebb::Error, Tree::Unsendable].any? { err.is_a?(it) }
      msg = plain ? err.message : "#{err.class}: #{err.message}"
      kept = "\n(previous pattern kept playing)" if id && scheduler.slots[id]
      evaluation&.error("#{where}#{msg}#{kept}", slot: id, error: err)
      warn "\e[31m#{where}#{msg}\e[0m#{kept}"
      nil
    end
  end
end
