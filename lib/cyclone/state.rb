# frozen_string_literal: true

# This file is part of Cyclone, a Ruby port of the Strudel / TidalCycles pattern language.
# Ported from Strudel <https://codeberg.org/uzu/strudel> (packages/pattern), (C) Strudel contributors,
# and TidalCycles <https://codeberg.org/uzu/tidal>, (C) Tidal contributors.
#
# Cyclone is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

module Cyclone
  # What a pattern is queried with: a span of time plus a hash of controls.
  class State
    attr_reader :span, :controls

    def initialize(span, controls = {})
      @span = span
      @controls = controls
      freeze
    end

    def set_span(span) = State.new(span, @controls)
    def with_span = State.new(yield(@span), @controls)
    def set_controls(controls) = State.new(@span, @controls.merge(controls))
  end
end
