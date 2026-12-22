# frozen_string_literal: true

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
require "plink"
require "minitest/autorun"

module PatternAssertions
  include Plink::DSL

  def ts(b, e) = Plink::TimeSpan.new(b, e)
  def hap(whole, part, value) = Plink::Hap.new(whole, part, value)

  def norm(haps)
    haps.map { |h| [h.whole&.begin, h.whole&.end, h.part.begin, h.part.end, h.value] }
        .sort_by { |wb, we, pb, pe, v| [pb, pe, wb || 0, we || 0, v.to_s] }
  end

  # Compares the first cycle of two patterns, ignoring context and order.
  def assert_same_first(expected, actual, msg = nil)
    assert_equal norm(Plink.reify(expected).first_cycle), norm(Plink.reify(actual).first_cycle), msg
  end

  def assert_same_span(expected, actual, b, e)
    assert_equal norm(Plink.reify(expected).strip_context.query_span(b, e)),
                 norm(Plink.reify(actual).strip_context.query_span(b, e))
  end

  def first_values(pat) = Plink.reify(pat).sort_haps_by_part.first_cycle_values
  def show_first(pat) = Plink.reify(pat).sort_haps_by_part.show_first_cycle.map { it.delete('"') }
end

class Minitest::Test
  include PatternAssertions
end
