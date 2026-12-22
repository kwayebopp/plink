# frozen_string_literal: true

require "test_helper"
require "cyclone/repl"

class REPLTest < Minitest::Test
  def setup
    @events = []
    Cyclone::REPL.scheduler = Cyclone::Scheduler.new(outputs: [@events.method(:<<)])
    @live = Cyclone::REPL.install(Object.new)
  end

  def teardown = Cyclone::REPL.scheduler.stop

  def test_d1_sets_and_gets
    @live.d1 @live.s("bd*2 sn")
    assert_equal [{ s: "bd" }, { s: "bd" }, { s: "sn" }], first_values(@live.d1)
  end

  def test_keyword_form
    @live.d2 s: "bd*2", n: "0 1"
    assert_equal [{ s: "bd", n: 0 }, { s: "bd", n: 1 }], first_values(@live.d2)
  end

  def test_strings_get_pattern_methods
    assert_equal [{ s: "bd" }, { s: "sn" }], first_values("bd sn".s)
    assert_equal %w[bd sn bd sn], first_values("bd sn".fast(2))
    assert_equal %w[bd sn], first_values(~"bd sn")
    assert_equal "bc", "abc".sub("a", ""), "String#sub keeps its meaning"
    assert_equal "aaa", "a" * 3
  end

  def test_errors_keep_the_previous_pattern
    @live.d1 @live.s("bd")
    _out, err = capture_io { @live.d1 { @live.s("bd [sn") } }
    assert_includes err, "expected \"]\""
    assert_includes err, "previous pattern kept playing"
    assert_equal [{ s: "bd" }], first_values(@live.d1)
    assert_raises(Cyclone::Mini::ParseError) { @live.d1 @live.s("bd [sn") }
    assert_equal [{ s: "bd" }], first_values(@live.d1)
  end

  def test_tempo
    @live.cps 1
    assert_in_delta 1.0, @live.cps
    @live.bpm 120
    assert_in_delta 0.5, @live.cps
  end

  def test_user_functions
    @live.fn(:octup) { |p| p.fmap { it.merge(speed: 2) } }
    assert_equal [{ s: "bd", speed: 2 }], first_values(@live.s("bd").octup)
    assert_equal [{ s: "bd", speed: 2 }], first_values(@live.octup.call(@live.s("bd")))
  end

  def test_hush
    @live.d1 @live.s("bd")
    @live.hush
    assert_nil @live.d1
  end
end
