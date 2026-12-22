# frozen_string_literal: true

require "test_helper"

# Ported from Strudel's packages/mini/test/mini.test.mjs
class MiniTest < Minitest::Test
  def minv(s) = first_values(mini(s))
  def mins(s) = show_first(mini(s))

  def test_single_and_rest
    assert_equal ["a"], minv("a")
    assert_empty minv("~")
    assert_equal mins("a ~ b [~ c]"), mins("a - b [- c]")
  end

  def test_cat
    assert_equal ["a: 0 - 1/2", "b: 1/2 - 1"], mins("a b")
    assert_equal ["a: 0 - 1/3", "b: 1/3 - 2/3", "c: 2/3 - 1"], mins("a b c")
  end

  def test_fast_slow
    assert_equal mins("[a a a] b"), mins("a*3 b")
    assert_equal mins("[a a a] [a a a a a]"), mins("[a*<3 5>]*2")
    assert_equal mins("a b"), mins("[a a a]/3 b")
    assert_equal mins("[a a] a"), mins("[a a a a a a a a]/[2 4]")
    assert_equal ["a: 0 - 2"], mins("a/2")
    assert_equal ["c3: 0 - 1"], mins("[c3 d3]/2")
    assert_equal ["c3: 0 - 1/2", "c3: 1/2 - 1"], mins("c3*2")
    assert_equal %w[c3 d3 c3 d3], minv("[c3 d3]*2")
  end

  def test_slowcat
    assert_equal ["a"], minv("<a b>")
    assert_equal ["b"], first_values(mini("<a b>")._early(1))
  end

  def test_brackets
    assert_equal ["c3: 0 - 1/2", "d3: 1/2 - 3/4", "e3: 3/4 - 1"], mins("c3 [d3 e3]")
    assert_equal ["c3: 0 - 1/2", "d3: 1/2 - 3/4", "e3: 3/4 - 7/8", "f3: 7/8 - 1"], mins("c3 [d3 [e3 f3]]")
  end

  def test_polymeter
    assert_equal mins("[a b a b a b, c d e c d e]"), mins("{a b, c d e}*3")
    assert_equal mins("[a b a b a b, c [d e] f c [d e] f]"), mins("{a b, c [d e] f}*3")
    assert_equal mins("[a b c a b c, d e d e d e]"), mins("{a b c, d e}*2")
    assert_equal mins("[a b a, c d e]"), mins("{a b, c d e}%3")
    assert_equal mins("[a b a b a, c d e c d]"), mins("{a b, c d e}%5")
    assert_equal mins("[a b a b a b, c d e c d e]"), mins("{a b, c d e}%6")
  end

  def test_commas
    assert_equal ["c3: 0 - 1", "e3: 0 - 1", "g3: 0 - 1"], mins("c3,e3,g3")
    assert_equal ["c3: 0 - 1/2", "e3: 0 - 1/2", "g3: 0 - 1/2", "f3: 1/2 - 1"], mins("[c3,e3,g3] f3")
  end

  def test_elongation_and_replication
    assert_equal ["a: 0 - 3/4", "b: 3/4 - 1"], mins("a@3 b")
    assert_equal ["a: 0 - 2/5", "b: 2/5 - 1"], mins("a@2 b@3")
    assert_equal ["a: 0 - 1/4", "a: 1/4 - 1/2", "a: 1/2 - 3/4", "b: 3/4 - 1"], mins("a!3 b")
    assert_equal mins("<a b c> <a b c> <a b c> d"), mins("[<a b c>]!3 d")
    assert_equal mins("a!3 b"), mins("a ! ! b")
    assert_equal mins("<a b c> <a b c> <a b c> d"), mins("[<a b c>]!! d")
    assert_equal mins("a@2 b@3"), mins("a _ b _ _")
    assert_equal mins("a _2 b _3"), mins("a @ b @ @")
  end

  def test_euclid
    assert_equal ["a: 0 - 1/8", "a: 3/8 - 1/2", "a: 3/4 - 7/8"], mins("a(3, 8)")
    assert_equal mins("a(3,8) a(5,16)"), mins("[a(<3 5>, <8 16>)]*2")
    assert_equal mins("a(3,8) a(3,16) a(5,8) a(5,16)"), mins("[a(<3 5>/2, <8 16>)]*4")
    assert_equal mins("a([3 5],[8 16])"), mins("a(3 5,8 16)")
    assert_equal ["a: 1/8 - 1/4", "a: 1/4 - 3/8", "a: 1/2 - 5/8", "a: 5/8 - 3/4", "a: 7/8 - 1"], mins("a(-3, 8)")
    assert_equal ["a: 0 - 3/8", "a: 3/8 - 3/4", "a: 3/4 - 1"], mins("a(3, -8)")
    assert_equal ["a: -1/8 - 1/8", "a: 1/8 - 1/4", "a: 1/4 - 1/2", "a: 1/2 - 5/8", "a: 5/8 - 7/8", "a: 7/8 - 9/8"],
                 mins("a(-3, -8)")
    assert_equal mins("a a b b"), mins("<a b>(2)*2")
    assert_equal mins("a b a a  a b a a  a c a a  a c a a"), mins("[a <b c>/2(1) a a]*4")
  end

  TOUSSAINT = {
    [1, 2] => "x ~", [1, 3] => "x ~ ~", [1, 4] => "x ~ ~ ~", [4, 12] => "x ~ ~ x ~ ~ x ~ ~ x ~ ~",
    [2, 5] => "x ~ x ~ ~", [3, 4] => "x x x ~", [3, 5] => "x ~ x ~ x", [3, 7] => "x ~ x ~ x ~ ~",
    [3, 8] => "x ~ ~ x ~ ~ x ~", [4, 7] => "x ~ x ~ x ~ x", [4, 9] => "x ~ x ~ x ~ x ~ ~",
    [4, 11] => "x ~ ~ x ~ ~ x ~ ~ x ~", [5, 6] => "x x x x x ~", [5, 7] => "x ~ x x ~ x x",
    [5, 8] => "x ~ x x ~ x x ~", [5, 9] => "x ~ x ~ x ~ x ~ x", [5, 11] => "x ~ x ~ x ~ x ~ x ~ ~",
    [5, 12] => "x ~ ~ x ~ x ~ ~ x ~ x ~", [5, 16] => "x ~ ~ x ~ ~ x ~ ~ x ~ ~ x ~ ~ ~",
    [7, 8] => "x x x x x x x ~", [7, 12] => "x ~ x x ~ x ~ x x ~ x ~",
    [7, 16] => "x ~ ~ x ~ x ~ x ~ ~ x ~ x ~ x ~", [9, 16] => "x ~ x x ~ x ~ x ~ x x ~ x ~ x ~",
    [11, 24] => "x ~ ~ x ~ x ~ x ~ x ~ x ~ ~ x ~ x ~ x ~ x ~ x ~",
    [13, 24] => "x ~ x x ~ x ~ x ~ x ~ x ~ x x ~ x ~ x ~ x ~ x ~"
  }.freeze

  def test_toussaint_euclid
    TOUSSAINT.each do |(p, s), target|
      assert_equal mins(target), mins("x(#{p},#{s})"), "x(#{p},#{s})"
      assert_equal mins(target.tr("~", "_")), mins("x(#{p},-#{s})"), "x(#{p},-#{s})"
    end
  end

  def test_degrade
    assert_equal(mini("a").degrade_by(0.5).query_span(0, 20).map { it.whole.begin },
                 mini("a?").query_span(0, 20).map { it.whole.begin })
    n = mini("a?").query_span(0, 1000).size
    assert_includes 459..541, n
    n = mini("a?0.8").query_span(0, 1000).size
    assert n.positive? && n < 230
  end

  def test_random_choice_independent
    values = mini("[a|b] [a|b]").query_span(0, 1000).sort_by { it.part.begin }.map(&:value)
    counts = values.each_slice(2).map(&:join).tally
    %w[aa ab ba bb].each { assert_includes 215..286, counts[it], it }
  end

  def test_random_choice_nested
    n = 900
    counts = mini("a | [b | c] | [d | e | f]").query_span(0, n).map(&:value).tally
    expected = { "a" => n / 3.0, "b" => n / 6.0, "c" => n / 6.0, "d" => n / 9.0, "e" => n / 9.0, "f" => n / 9.0 }
    chisq = -n + expected.sum { |k, e| (counts[k]**2) / e }
    assert chisq <= 15.086, "chisq #{chisq}"
  end

  def test_lists_and_ranges
    assert_equal [%w[a b], ["c", "d", %w[e f]], "g"], minv("a:b c:d:[e:f] g")
    assert_equal [0, 1, 2, 3, 4], minv("0 .. 4")
    assert_equal mins("[0 1 2] [1 2 3 4]"), mins("[<0 1> .. <2 4>]*2")
  end

  def test_feet
    assert_equal mins("a [b c]"), mins("a . b c")
    assert_equal mins("a [b c] [[d e f] [g h]]"), mins("a . b c . [d e f . g h]")
  end

  def test_step_marking
    {
      "a [^b c]" => 4, "[^b c]!3" => 6, "[a b c] [d [e f]]" => 2, "^[a b c] [d [e f]]" => 2,
      "[a b c] [d [^e f]]" => 8, "[a b c] [^d [e f]]" => 4, "[^a b c] [^d [e f]]" => 12,
      "[^a b c] [d [^e f]]" => 24, "[^a b c d e]" => 5
    }.each { |src, steps| assert_equal steps, mini(src).steps, src }
  end

  def test_numbers
    assert_equal [1, -2, 0.5, 1.5], minv("1 -2 .5 1.5")
  end

  def test_locations
    locs = mini("bd*2 [sd cp]").first_cycle(with_context: true).map { it.context[:locations] }
    assert_equal [{ start: 0, end: 2 }, { start: 3, end: 4 }], locs.first
    assert_equal [{ start: 6, end: 8 }], locs[2]
    assert_equal [{ start: 9, end: 11 }], locs[3]
  end

  def test_parse_errors_point_at_the_problem
    err = assert_raises(Cyclone::Mini::ParseError) { mini("bd [sn") }
    assert_equal 6, err.offset
    assert_includes err.message, "^"
  end

  def test_strings_are_mini_notation_everywhere
    assert_same_first "a*2 b", fastcat("a*2", "b").fast(1)
    assert_same_first mini("a a a"), pure("a").fast("3")
  end
end
