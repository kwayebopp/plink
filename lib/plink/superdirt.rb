# frozen_string_literal: true

# This file is part of Plink, a Ruby port of the Strudel / TidalCycles pattern language.
# Ported from Strudel <https://codeberg.org/uzu/strudel> (packages/pattern), (C) Strudel contributors,
# and TidalCycles <https://codeberg.org/uzu/tidal>, (C) Tidal contributors.
#
# Plink is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

module Plink
  # Sends scheduler events to SuperDirt as /dirt/play OSC bundles.
  class SuperDirt
    # d1 to d12 each get their own orbit, as in Tidal, so one slot's reverb
    # or delay settings don't change another's. SuperDirt has 12 by default.
    ORBITS = (1..12).to_h { ["d#{it}", it - 1] }.freeze

    attr_reader :client

    def initialize(host: "127.0.0.1", port: 57_120)
      @client = OSC::Client.new(host, port)
      @warned = false
    end

    def call(event)
      params = self.class.params(event)
      return warn_once(event.value) unless params

      @client.send_bundle(event.time, OSC.message("/dirt/play", *params))
    end

    # The orbit SuperDirt is told to play the event on: the pattern's own, or
    # else the slot's. nil when neither has one, which plays on orbit 0.
    def self.orbit(event)
      own = event.value[:orbit] if event.value.is_a?(Hash)
      own = own.first if own.is_a?(Array)
      own.nil? ? ORBITS[event.id.to_s] : own
    end

    # The flat key/value argument list for /dirt/play, or nil when the value
    # can't be played (it isn't a control map).
    def self.params(event)
      value = event.value
      value = { s: value } if value.is_a?(String)
      return nil unless value.is_a?(Hash)

      base = { _id_: event.id.to_s, cps: event.cps, cycle: event.cycle, delta: event.delta,
               orbit: orbit(event) }.compact
      # color is for editors that highlight events, not for the synth.
      base.merge(value.compact).reject { |k, _| (k.start_with?("_") && k != :_id_) || k == :color }.flat_map do |k, v|
        v = v.to_f if v.is_a?(Rational)
        v = v.first if v.is_a?(Array)
        [k.to_s, v]
      end
    end

    private

    def warn_once(value)
      return if @warned

      @warned = true
      Plink.logger.warn("can't play #{value.inspect}: values must be control maps. " \
                        "Hint: add .s or .n, e.g. s(\"bd sn\")")
    end
  end
end
