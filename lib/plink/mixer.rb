# frozen_string_literal: true

# This file is part of Plink, a Ruby port of the Strudel / TidalCycles pattern language.
#
# Plink is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

module Plink
  # Mixer strips: a level, a filter and two effect sends for each slot, which
  # change the slot's events on their way to the outputs. The Scheduler keeps
  # them by slot name, so they outlast patterns.
  module Mixer
    RANGES = { level: 0..1.5, filter: -1..1, reverb: 0..1, delay: 0..1 }.freeze
    DEFAULTS = { level: 1, filter: 0, reverb: 0, delay: 0 }.freeze

    class << self
      # The settings, kept within their ranges. Raises ArgumentError on an
      # unknown one or one that isn't a number, so nothing is half set.
      def check(settings)
        settings.to_h do |key, value|
          range = RANGES[key] or raise ArgumentError, "mix: no setting #{key} (there are #{RANGES.keys.join(', ')})"
          unless value.is_a?(Integer) || value.is_a?(Rational) || (value.is_a?(Float) && value.finite?)
            raise ArgumentError, "mix: #{key} must be a number"
          end

          value = value.to_f if value.is_a?(Rational)
          [key, value.clamp(range)]
        end
      end

      # An event's value after the strip, or nil if it shouldn't be sent.
      def apply(strip, value)
        return value if strip == DEFAULTS
        return if strip[:level].zero?

        value = { s: value } if value.is_a?(String)
        value.is_a?(Hash) ? value.merge(changes(strip, value)) : value
      end

      private

      def changes(strip, value)
        out = {}
        level, filter, reverb, delay = strip.values_at(:level, :filter, :reverb, :delay)
        out[:gain] = adjust(value[:gain], 1) { it * level } unless level == 1
        # djf filters nothing at 0.5, takes away highs below and lows above.
        out[:djf] = (filter + 1) / 2.0 unless filter.zero?
        if reverb.positive?
          out[:room] = adjust(value[:room], 0) { [it + reverb, 1].min }
          out[:size] = 0.7 if value[:size].nil?
        end
        if delay.positive?
          out[:delay] = adjust(value[:delay], 0) { [it + delay, 1].min }
          # 3/16 of a cycle: lock counts delaytime in cycles.
          out.merge!(delaytime: 0.1875, lock: 1) if value[:delaytime].nil?
          out[:delayfeedback] = 0.5 if value[:delayfeedback].nil?
        end
        out
      end

      # SuperDirt gets the first of a list. What isn't a number stays as it is.
      def adjust(value, default)
        number = value.is_a?(Array) ? value.first : value
        number = default if number.nil?
        number.is_a?(Numeric) ? yield(number) : value
      end
    end
  end
end
