# frozen_string_literal: true

require "test_helper"

class SourceTest < Minitest::Test
  include Plink::DSL

  def mark(code, line: 0, locals: []) = Plink::Source.mark(code, source: "set.rb", gen: 3, line:, locals:)

  # The text each highlight of the pattern's first cycles points at.
  def words(code, cycles: 1, line: 0)
    pat = Plink.reify(binding.eval(mark(code, line:), "set.rb", line + 1)) # rubocop:disable Security/Eval
    lines = code.lines
    (0...cycles).flat_map { pat.query_span(it, it + 1) }.map do |hap|
      (hap.context[:locations] || []).filter_map { it[:at] }.uniq.map do |source, gen, at, from, to|
        assert_equal ["set.rb", 3], [source, gen]
        lines[at - line][from...to]
      end
    end
  end

  def test_words_point_at_the_source
    assert_equal [%w[bd], %w[sn], %w[cp]], words('s("bd [sn cp]")')
    assert_equal [%w[0 bd], %w[1 bd]], words('s("bd").n("<0 1>")', cycles: 2)
    assert_equal [%w[bd], %w[sn]], words("s 'bd sn'", line: 7)
    assert_equal [%w[bd], %w[sn]], words("s %(bd sn)")
    assert_equal [%w[0 2]] * 3, words('n("0 .. 2")').map(&:sort)
    assert_equal [%w[2 bd]] * 2, words('s("bd*2")').map(&:sort)
  end

  def test_columns_count_code_points
    assert_equal [%w[bd], %w[sn]], words('x = "é😀"; s("bd sn")')
    assert_equal [%w[é], %w[bd]], words('s("é bd")')
  end

  def test_words_on_later_lines
    assert_equal [%w[bd], %w[sn], %w[hh]], words("s(\"bd\n  sn\n hh\")", line: 4)
  end

  def test_no_place_for_text_that_differs_from_the_source
    [<<~'A', <<~'B', <<~C, <<~D, <<~E].each { assert_empty words(it).flatten, it }
      s("bd\tsn")
    A
      s("b#{"d"}")
    B
      s("b" "d")
    C
      s(<<~X)
        bd
      X
    D
      s("bd".sub("b", "s"))
    E
  end

  def test_code_does_the_same_when_marked
    <<~'CODE'.lines.each do |code|
      case "a"; in "a" then 1 end
      ("a" in "a")
      "a" => "a"
      { "a" => 1 }
      %w[a b]
      ?a
      format"b"
      true ?"a":"b"
      [*"a", -"b", "c"[0], ("d" if "e")]
      x = "a"; x << "b"; x
      "#{"a"}b"
      "a" "b"
      "é".size + "日本".size
      def y(a = "b") = a; y
    CODE
      assert_equal [ruby(code)], [ruby(mark(code))], code
    end
    assert_equal 3, ruby(mark("'a\n'\n__LINE__"))
  end

  def ruby(code) = binding.eval(code) # rubocop:disable Security/Eval

  # With a local called s, `s "bd"` is still a call.
  def test_names_that_are_also_variables
    s = 1
    assert_equal 1, s
    pat = eval(mark('s "bd"', locals: [:s]), binding) # rubocop:disable Security/Eval
    assert_equal [{ s: "bd" }], pat.first_cycle.map(&:value)
  end

  def test_broken_code_is_left_alone
    assert_equal 'd1 s("bd', mark('d1 s("bd')
  end

  def test_changed_strings_have_no_place
    str = ruby(mark('+"bd sn"'))
    assert Plink::Source.place(str)
    str << " hh"
    assert_nil Plink::Source.place(str)
  end
end
