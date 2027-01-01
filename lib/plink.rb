# frozen_string_literal: true

# This file is part of Plink, a Ruby port of the Strudel / TidalCycles pattern language.
# Ported from Strudel <https://codeberg.org/uzu/strudel> (packages/pattern), (C) Strudel contributors,
# and TidalCycles <https://codeberg.org/uzu/tidal>, (C) Tidal contributors.
#
# Plink is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

require_relative "plink/version"
require_relative "plink/time_span"
require_relative "plink/state"
require_relative "plink/hap"
require_relative "plink/pattern"
require_relative "plink/register"
require_relative "plink/atoms"
require_relative "plink/composers"
require_relative "plink/operators"
require_relative "plink/time_structure"
require_relative "plink/signal"
require_relative "plink/euclid"
require_relative "plink/stepwise"
require_relative "plink/source"
require_relative "plink/mini"
require_relative "plink/tonal"
require_relative "plink/controls"
require_relative "plink/sampling"
require_relative "plink/extras"
require_relative "plink/tree"
require_relative "plink/osc"
require_relative "plink/mixer"
require_relative "plink/scheduler"
require_relative "plink/superdirt"
require_relative "plink/ebb"

# Plink: live-code algorithmic patterns in Ruby.
#
#   require "plink"
#   include Plink::DSL
#   s("bd*2 [sn cp]").fast("<1 2>").every(3) { it.rev }
module Plink
  extend DSL
end
