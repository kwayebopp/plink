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

  def test_control_map_given_to_s_warns
    vals = first_values(s(ctrl(gain: "0.8*8"))) # as from s("hh*8".gain(0.8)) in the REPL
    refute(vals.any? { it.key?(:s) }, "no sound name survives, which is why this deserves a warning")
    assert_equal 1, warnings.size
    assert_includes warnings.first, "s(...) got a control map"
    assert_includes warnings.first, "check the parentheses"
  end

  def test_converting_own_control_values_is_quiet
    n("0 2").scale(:minor).n.first_cycle
    s("bd").n("1").s.first_cycle
    assert_empty warnings
  end

  def test_non_numbers_for_fast_slow_ply_hurry_warn_and_go_silent
    %i[fast slow ply hurry].each do |fn|
      assert_empty first_values(s("bd").public_send(fn, "x")), fn
    end
    expected = %i[fast slow ply hurry].map do |fn|
      %(plink: warning: #{fn}("x"): expected a number, so the pattern is silent)
    end
    assert_equal expected, warnings
  end

  def test_numbers_and_numeric_strings_are_quiet
    s("bd").fast(2).slow("<1 2>").ply("2 3").hurry(1.5).query_span(0, 2)
    s("bd").fast("2").first_cycle
    assert_empty warnings
  end

  def test_each_d1_warns_again
    Plink::REPL.scheduler = Plink::Scheduler.new(outputs: [])
    live = Plink::REPL.install(Object.new)
    live.d1 live.ctrl(s: "bd", gian: 1)
    live.d1 live.ctrl(s: "bd", gian: 1)
    assert_equal(2, warnings.count { it.include?(":gian") })
  ensure
    Plink::REPL.scheduler.stop
  end
end
