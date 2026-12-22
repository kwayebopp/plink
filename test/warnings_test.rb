# frozen_string_literal: true

require "test_helper"
require "stringio"
require "plink/repl"

class WarningsTest < Minitest::Test
  def setup
    @old_logger = Plink.instance_variable_get(:@logger)
    @out = StringIO.new
    Plink.logger = nil
    Plink.logger.reopen(@out)
    Plink.reset_warnings
  end

  def teardown
    Plink.logger = @old_logger
    Plink.reset_warnings
  end

  def warnings = @out.string.lines.map(&:chomp)

  def test_misspelled_control_warns_once_with_suggestion
    pat = ctrl(s: "bd", gian: 1)
    2.times { pat.query_span(0, 2) }
    ctrl(s: "sn", gian: 0.5).first_cycle
    assert_equal ["plink: warning: unknown control :gian (did you mean :gain?)"], warnings
  end

  def test_unknown_but_unlike_any_control_is_quiet
    ctrl(s: "superfoo", detune: 0.3, voice: 2).first_cycle
    assert_empty warnings
  end

  def query!(pat, to = 1) = pat.query_span(0, to, propagate_exceptions: true)

  def test_control_map_given_to_s_raises
    err = assert_raises(ArgumentError) { query!(s(ctrl(gain: "0.8*8"))) } # as from s("hh*8".gain(0.8))
    assert_includes err.message, "s(...) got a control map"
    assert_includes err.message, "check the parentheses"
    assert_raises(ArgumentError) { query!(n(ctrl(gain: 1))) }
  end

  def test_control_map_that_has_the_key_is_fine
    assert_equal [{ s: "bd", gain: 1 }], first_values(s(ctrl(s: "bd", gain: 1)))
  end

  def test_converting_own_control_values_is_quiet
    n("0 2").scale(:minor).n.first_cycle
    s("bd").n("1").s.first_cycle
    assert_empty warnings
  end

  def test_non_numbers_for_fast_slow_ply_hurry_raise
    %i[fast slow ply hurry].each do |fn|
      err = assert_raises(ArgumentError, fn) { query!(s("bd").public_send(fn, "x")) }
      assert_equal %(#{fn}("x"): expected a number), err.message
    end
  end

  def test_numbers_and_numeric_strings_are_quiet
    s("bd").fast(2).slow("<1 2>").ply("2 3").hurry(1.5).query_span(0, 2)
    s("bd").fast("2").first_cycle
    assert_empty warnings
  end

  def live
    Plink::REPL.scheduler = Plink::Scheduler.new(outputs: [])
    Plink::REPL.install(Object.new)
  end

  def test_d1_rejects_these_mistakes_and_keeps_the_working_pattern
    l = live
    l.d1 l.s("bd")
    _, err = capture_io do
      l.d1 l.s(l.ctrl(gain: 0.8))
      l.d1 l.s("bd").fast("x")
    end
    assert_includes err, "s(...) got a control map"
    assert_includes err, %(fast("x"): expected a number)
    assert_equal [{ s: "bd" }], first_values(l.d1)
  ensure
    Plink::REPL.scheduler.stop
  end

  def test_bad_value_in_a_later_cycle_falls_back_to_previous_pattern
    l = live
    l.d1 l.s("bd")
    l.d1 l.s("sn").fast("<1 x>") # cycle 0 is fine, cycle 1 raises
    sched = Plink::REPL.scheduler
    assert_equal [{ s: "bd" }], sched.send(:query_slot, :d1, sched.slots[:d1], 1.0, 2.0).map(&:value)
    assert_includes warnings.last, "d1 failed: ArgumentError: fast(\"x\"): expected a number"
  ensure
    Plink::REPL.scheduler.stop
  end

  def test_each_d1_warns_again
    l = live
    l.d1 l.ctrl(s: "bd", gian: 1)
    l.d1 l.ctrl(s: "bd", gian: 1)
    assert_equal(2, warnings.count { it.include?(":gian") })
  ensure
    Plink::REPL.scheduler.stop
  end
end
