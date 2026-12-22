# frozen_string_literal: true

# This file is part of Cyclone, a Ruby port of the Strudel / TidalCycles pattern language.
# Ported from Strudel <https://codeberg.org/uzu/strudel> (packages/pattern), (C) Strudel contributors,
# and TidalCycles <https://codeberg.org/uzu/tidal>, (C) Tidal contributors.
#
# Cyclone is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

require_relative "cyclone/version"
require_relative "cyclone/time_span"
require_relative "cyclone/state"
require_relative "cyclone/hap"
require_relative "cyclone/pattern"
require_relative "cyclone/register"
require_relative "cyclone/atoms"
require_relative "cyclone/composers"
require_relative "cyclone/operators"
require_relative "cyclone/time_structure"
require_relative "cyclone/signal"
require_relative "cyclone/euclid"
require_relative "cyclone/stepwise"
require_relative "cyclone/mini"
require_relative "cyclone/tonal"
require_relative "cyclone/controls"
require_relative "cyclone/sampling"
require_relative "cyclone/osc"
require_relative "cyclone/scheduler"
require_relative "cyclone/superdirt"

# Cyclone: live-code algorithmic patterns in Ruby.
#
#   require "cyclone"
#   include Cyclone::DSL
#   s("bd*2 [sn cp]").fast("<1 2>").every(3) { it.rev }
module Cyclone
  extend DSL
end
