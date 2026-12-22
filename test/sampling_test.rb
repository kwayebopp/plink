# frozen_string_literal: true

require "test_helper"

class SamplingTest < Minitest::Test
  def test_jux_pans_original_left_and_transformed_right
    vals = first_values(s("bd sn").jux(:rev))
    assert_equal [{ s: "bd", pan: 0.0 }, { s: "sn", pan: 1.0 }, { s: "sn", pan: 0.0 }, { s: "bd", pan: 1.0 }], vals
    assert_equal([0.25, 0.75], first_values(s("bd").jux_by(0.5, :rev)).map { it[:pan] })
  end

  def test_chop_and_striate
    chopped = first_values(s("bev").chop(2)).map { it.values_at(:begin, :end) }
    assert_equal [[0, Rational(1, 2)], [Rational(1, 2), 1]], chopped
    assert_equal([0, 0, Rational(1, 2), Rational(1, 2)], first_values(s("bev*2").striate(2)).map { it[:begin] })
  end

  def test_slice_and_splice
    assert_equal([0, Rational(1, 2)], first_values(s("bev").slice(4, "0 2")).map { it[:begin] })
    sp = first_values(s("bev").splice(4, "0 2"))
    assert_equal([0.5, 0.5], sp.map { it[:speed] })
    assert_equal(%w[c c], sp.map { it[:unit] })
  end

  def test_loop_at
    haps = s("break").loop_at(2).query_span(0, 2)
    assert_equal 1, haps.size
    assert_equal({ s: "break", speed: 0.5, unit: "c" }, haps.first.value)
  end

  def test_ranges_are_sequences
    assert_equal([0, 1, 2, 3], first_values(n(0..3)).map { it[:n] })
  end

  def test_superdirt_drops_internal_keys
    hap = s("bev").slice(4, "0").first_cycle.first
    ev = Cyclone::Scheduler::Event.new(id: :d1, hap:, cycle: 0.0, cps: 0.5, delta: 2.0, time: 0.0)
    refute_includes Cyclone::SuperDirt.params(ev), "_slices"
  end
end
