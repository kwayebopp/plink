# frozen_string_literal: true

require "test_helper"

# Largely ported from Strudel's packages/pattern/test/pattern.test.mjs
class PatternTest < Minitest::Test
  def sq(*xs) = fastcat(*xs)
  def n_(v) = Cyclone.reify(v).fmap { { n: it } }
  def st(b, e) = Cyclone::State.new(ts(b, e))
  def first_value(pat) = pat.first_cycle.first.value

  def test_time_span
    assert_equal ts(0, 1), ts(0, 1)
    assert_equal [ts(0, 1), ts(1, 2), ts(2, Rational(5, 2))], ts(0, Rational(5, 2)).span_cycles
    assert_equal ts(Rational(1, 2), 1), ts(0, 1).intersection!(ts(Rational(1, 2), 2))
    assert_nil ts(0, 1).intersection(ts(1, 2))
    assert_raises(ArgumentError) { ts(0, 1).intersection!(ts(2, 3)) }
  end

  def test_hap
    assert hap(ts(0, 1), ts(0, 1), "a").onset?
    refute hap(ts(0, 1), ts(Rational(1, 2), 1), "a").onset?
    refute hap(nil, ts(0, 1), "a").onset?
    assert_equal ts(0, 2), hap(ts(0, 2), ts(0, 1), "a").whole_or_part
    assert_equal ts(0, 1), hap(nil, ts(0, 1), "a").whole_or_part
  end

  def test_pure_and_fmap
    assert_equal [hap(ts(0, 1), ts(0, 1), "hello")], pure("hello").query(st(0, 1))
    assert_equal 4, first_value(pure(3).fmap { it + 1 })
  end

  def test_add_alignments
    assert_equal 9, first_value(add(pure(4), pure(5)))
    assert_equal 9, first_value(add(4, 5))
    assert_equal 7, first_value(pure(3).add(pure(4)))
    assert_equal 7, first_value(pure(3).add.in(pure(4)))
    assert_same_first sq(5, 6).struct(true), sq(1, 2).add.out(4)
    assert_equal [hap(ts(Rational(1, 3), Rational(1, 2)), ts(Rational(1, 3), Rational(1, 2)), 6),
                  hap(ts(Rational(1, 2), Rational(2, 3)), ts(Rational(1, 2), Rational(2, 3)), 7)],
                 sq(1, 2).add.mix(sq(silence, 5, silence)).first_cycle
    four = slowcat(sq(1, 2, 3, 4), 5, sq(6, 7, 8, 9), 10)
    assert_same_first sq(26, 27, 36, 37), four.add.reset(sq(20, 30)).early(2)
    assert_same_first sq(21, 22, 31, 32), four.add.restart(sq(20, 30)).early(2)
    assert_same_first sq([11, 21, 31], [[12, 22, 32], [13, 23, 33]]), sq(1, [2, 3]).add.squeeze(sq(10, 20, 30))
    assert_same_first sq([11, [12, 13]], [21, [22, 23]], [31, [32, 33]]),
                      sq(1, [2, 3]).add.squeezeout(sq(10, 20, 30))
    assert_same_first n_(sq(11, [12, 13])), n_(sq(1, [2, 3])).add(n_(10))
  end

  def test_keep_and_keepif
    assert_equal 3, first_value(pure(3).keep(pure(4)))
    assert_same_first sq(1, 2).struct(true), sq(1, 2).keep.out(4)
    four = slowcat(sq(1, 2, 3, 4), 5, sq(6, 7, 8, 9), 10)
    assert_same_first sq(6, 7, 6, 7), four.keep.reset(sq(20, 30)).early(2)
    assert_same_first sq(1, 2, 1, 2), four.keep.restart(sq(20, 30)).early(2)
    assert_same_first sq(3, silence), sq(3, 4).keepif(sq(true, false))
    assert_same_first sq(1, silence), pure(1).keepif.out(sq(true, false))
    assert_same_first sq(silence, silence, 6, 7), four.keepif.reset(sq(false, true)).early(2)
    assert_same_first sq([1, 1, silence], [[2, 2, silence], [3, 3, silence]]),
                      sq(1, [2, 3]).keepif.squeeze(sq(true, true, false))
  end

  def test_arithmetic
    assert_equal(-1, first_value(pure(3).sub(pure(4))))
    assert_equal 6, first_value(pure(3).mul(pure(2)))
    assert_in_delta 1.5, first_value(pure(3).div(pure(2)))
    assert_equal 13, first_value(pure(3) + 10)
    assert_equal 13, first_value(10 + pure(3))
    assert_equal(-3, first_value(-pure(3)))
  end

  def test_set
    assert_equal({ a: 4, b: 6, c: 7 }, first_value(pure({ a: 4, b: 6 }).set(pure({ c: 7 }))))
    assert_same_first sq({ a: 4, b: 2, c: 5 }).fast(3),
                      sq({ a: 1, b: 2 }, { a: 2, b: 2 }, { a: 3, b: 2 }).set({ a: 4, c: 5 })
    assert_same_first sq(4).fast(3), sq(1, 2, 3).set(4)
    assert_same_first pure(4).mask(sq(true, true)), sq(1, 2).set.out(4)
    assert_same_first sq(%w[a b c], [%w[a b c], %w[a b c]]), sq(1, [2, 3]).set.squeeze(sq("a", "b", "c"))
  end

  def test_stack
    assert_equal %w[a b c], stack("a", "b", "c").first_cycle_values
    assert_same_first stack("a", sq("b", "c")), stack("a", %w[b c])
  end

  def test_fast_gap_and_compress
    assert_equal norm(sq(%w[a b c], silence).first_cycle), norm(sq("a", "b", "c")._fast_gap(2).first_cycle)
    assert_equal norm(sq(%w[a b c], silence, %w[a b c], silence).first_cycle),
                 norm(sq("a", "b", "c")._fast_gap(2).fast(2).first_cycle)
    half = Rational(1, 2)
    assert_equal [hap(ts(0, 1), ts(0, half), "a"), hap(ts(half, Rational(3, 2)), ts(1, Rational(3, 2)), "a")],
                 pure("a").slow(2)._fast_gap(2).strip_context.query_span(0, 2)
    assert_same_first sq(silence, "a", silence, silence), pure("a")._compress_span(ts(Rational(1, 4), Rational(1, 2)))
  end

  def test_fast
    assert_equal 2, pure("a").fast(2).first_cycle.size
    assert_equal 3, pure("a").fast(sq(1, 4)).first_cycle.size
    assert_same_first stack(pure("a").fast(sq(1, silence)), sq(silence, %w[a a])), pure("a").fast(sq(1, 4))
    assert_same_first sq(1, 2, 3).fast(sq(1, 2)), fast(sq(1, 2), sq(1, 2, 3))
    assert_same_first sq(1, 2, 3).fast(sq(1, 2)), fast(sq(1, 2)).call(sq(1, 2, 3))
    assert_same_first sq(3, 2, 1), sq(1, 2, 3).fast(-1)
  end

  def test_slow_inside_outside
    assert_equal 1, pure("a").slow(2).first_cycle.size
    assert_same_first sq(2, 1, 4, 3), sq(1, 2, 3, 4).inside(2, :rev)
  end

  def test_filter_values
    assert_equal [true], pure(true).filter_values { it }.first_cycle_values
    assert_empty pure(false).filter_values { it }.first_cycle
  end

  def test_when
    assert_equal 2, pure("a").when(pure(true)) { it._fast(2) }.first_cycle.size
    assert_equal 1, pure("a").when(pure(false)) { it._fast(2) }.first_cycle.size
    assert_equal norm(sq(13, 10, 13, 10).first_cycle),
                 norm(pure(10).when(slowcat(true, false)) { it.add(3) }.fast(4).first_cycle)
  end

  def test_cat
    assert_equal %w[a b], sq(pure("a"), pure("b")).first_cycle_values
    assert_same_first sq("a", "b", "c"), sq("a", "b", "c").late(1_000_000)
    assert_empty slowcat.first_cycle
    assert_equal ["a"], slowcat("a", "b").first_cycle_values
    assert_equal ["b"], slowcat("a", "b")._early(1).first_cycle_values
    assert_equal ["b"], slowcat("a", slowcat("b", "c"))._early(1).first_cycle_values
    assert_equal ["c"], slowcat("a", slowcat("b", "c"))._early(3).first_cycle_values
    assert_same_first sq("a", %w[b c]).fast(2), slowcat("a", %w[b c]).fast(4)
  end

  def test_slowcat_prime
    pat = slowcat_prime(sq(0, 1, 2, 3).slow(2), sq(4, 5, 6, 7).slow(2)).fast(4)
    assert_equal [0, 1, 6, 7, 0, 1, 6, 7], pat.sort_haps_by_part.first_cycle_values
    assert_equal [0, 1, 6, 7, 0, 1, 6, 7], pat.late(8).sort_haps_by_part.first_cycle_values
  end

  def test_arp
    assert_equal %w[a b c a b c a b], stack("a", "b", "c").arp(sq(-3, -2, -1, 0, 1, 2, 3, 4)).first_cycle_values
  end

  def test_rev_revv_palindrome
    assert_equal %w[c b a], sq("a", "b", "c").rev.sort_haps_by_part.first_cycle_values
    assert_equal norm(sq("b", "a", "d", "c").first_cycle), norm(sq("a", "b", "c", "d").slow(2).rev.fast(2).first_cycle)
    assert_equal norm(sq("d", "c", "b", "a").first_cycle), norm(sq("a", "b", "c", "d").slow(2).revv.fast(2).first_cycle)
    assert_equal %w[a b c c b a], sq("a", "b", "c").palindrome.fast(2).sort_haps_by_part.first_cycle_values
  end

  def test_polyrhythm_polymeter
    assert_same_first stack(sq("a", "b"), "c"), polyrhythm(%w[a b], ["c"])
    assert_same_first stack(sq("a", "b", "c", "a", "b", "c"), sq("d", "e", "d", "e", "d", "e")),
                      polymeter(%w[a b c], %w[d e]).fast(2)
  end

  def test_first_of
    expected = sq(sq("a", "a"), "a", "a")
    assert_same_first expected, pure("a").first_of(3) { it._fast(2) }._fast(3)
    assert_same_first expected, every(3, fast(2), pure("a"))._fast(3)
    assert_same_first expected, every(pure(3), fast(2), pure("a"))._fast(3)
    assert_same_first expected, pure("a").every(3, fast(2))._fast(3)
    assert_same_first sq(6, 7, 8, 3, 4, 5, 3, 4, 5, 6, 7, 8, 3, 4, 5), sq(3, 4, 5).first_of(3, add(3)).fast(5)
    assert_same_first sq(2, 3, 4, 3, 4, 5, 2, 3, 4, 3, 4, 5, 2, 3, 4), sq(3, 4, 5).first_of(2, sub(1)).fast(5)
    assert_same_first sq(5, 6, 7, 3, 4, 5), sq(3, 4, 5).first_of(3, add(3)).first_of(2, sub(1)).fast(2)
  end

  def test_function_arguments
    sq(sq(4, 3), sq(1, 2))
    assert_same_first sq(2, 1), sq(1, 2).every(1, :rev)
    assert_same_first sq(12, 11), sq(1, 2).every(1, rev >> add(10))
    assert_same_first sq(12, 11), sq(1, 2).every(1) { (it + 10).rev }
  end

  def test_brak_timecat
    assert_same_first sq("a", "b", sq(silence, "a"), sq("b", silence)), sq("a", "b").brak._fast(2)
    assert_same_first timecat([1, "a"], [0.5, "a"], [0.5, "a"]), sq("a", %w[a a])
  end

  def test_struct_mask_invert
    assert_same_first sq("a", silence, "a"), pure("a").struct(sq(true, false, true))
    assert_same_first sq("a", silence, "a"), struct(sq(true, false, true), pure("a"))
    assert_same_first sq(1, silence, 3), sq(1, 2, 3).mask(sq(true, false, true))
    assert_same_first sq(false, true, false), sq(true, false, true).invert
  end

  def test_context
    pat = pure("a").set_context({ foo: 1 })
    assert_equal({ foo: 1 }, pat.first_cycle(with_context: true).first.context)
    pat = pure("a").with_context { it.merge(bar: 2) }
    assert_equal 2, pat.first_cycle(with_context: true).first.context[:bar]
  end

  def test_apply_layer_off_superimpose
    assert_same_first sq(1, 2, 3).fast(2), sq(1, 2, 3).apply(fast(2))
    assert_same_first stack(sq(1, 2, 3) + 1, sq(1, 2, 3) + 2), sq(1, 2, 3).layer(add(1), add(2))
    assert_same_first stack(sq(1, 2), sq(1, 2).late(0.25) + 10), sq(1, 2).off(0.25) { it + 10 }
    assert_same_first stack(sq(1, 2), sq(2, 1)), sq(1, 2).superimpose(:rev)
  end

  def test_early
    assert_same_first sq(2, 3, 1), sq(1, 2, 3).early(Rational(1, 3))
  end

  def test_squeeze_join
    assert_same_first sq(%w[b c], [%w[b c], %w[b c]]), sq("a", %w[a a]).fmap { sq("b", "c") }.squeeze_join
    assert_equal [3], pure(time.struct(true)).squeeze_join.query_span(3, 4).map(&:value)
  end

  def test_ply_range_run_randrun
    assert_same_first sq(pure("a").fast(3), [pure("b").fast(3), pure("c").fast(3)]), sq("a", %w[b c]).ply(3)
    assert_equal 6, sq(1, 2, 3).ply(2).early(8).first_cycle.size
    assert_same_first sq(0, 0.5), sq(0, 0).range(sq(0, 0.5), 1)
    assert_same_first sq(1000, 1025, 1050, 1075), sq(-1, -0.5, 0, 0.5).range2(1000, 1100)
    assert_same_first sq(0, 1, 2, 3), Cyclone.run(4)
    assert_same_first sq(0, 1, 2, 3), Cyclone.run(4).late(1)
    assert_same_first sq(2, 1, 3, 0), randrun(4)
    assert_same_first sq(1, 2, 0, 3), randrun(4).late(1)
  end

  def test_ribbon_linger_squeeze_alignment
    assert_same_first sq(2, 3, 4, 5), cat(0, 1, 2, 3, 4, 5, 6, 7).ribbon(2, 4).fast(4)
    assert_same_first sq(0, 1, 0, 1, 0, 1, 0, 1), sq(0, 1, 2, 3, 4, 5, 6, 7).linger(0.25)
    assert_same_first sq(5, 6, 6, 7), sq(1, 2).add.squeeze(sq(4, 5))
  end

  def test_defragment
    assert_equal 1, stack(pure("a").mask(sq(1, 0)), pure("a").mask(sq(0, 1))).defragment_haps.first_cycle.size
  end

  def test_press_chunk_repeat_cycles
    assert_same_first sq([silence, 1], [silence, 2]), sq(1, 2).press
    assert_same_first sq(10, 2, 3, 4, 1, 20, 3, 4, 1, 2, 30, 4, 1, 2, 3, 40).slow(4).fast(4),
                      sq(1, 2, 3, 4).chunk(4) { it * 10 }.fast(4)
    assert_same_first sq(10, 2, 3, 4), sq(1, 2, 3, 4).fast_chunk(4) { it * 10 }
    assert_equal [0, 0, 1, 1], slowcat(0, 1, 2, 3).repeat_cycles(2).fast(4).sort_haps_by_part.first_cycle_values
  end

  def test_steps
    assert_equal 4, sq(0, 1, 2, 3).linger(4).steps
    assert_equal 4, sq(0, 1, 2, 3).iter(4).steps
    assert_equal 4, sq(0, 1, 2, 3).fast(4).steps
    assert_equal 4, sq(0, 1, 2, 3).rev.steps
    assert_equal 10, sq(1).segment(10).steps
    assert_equal 3, sq(1, 0, 1).invert.steps
    assert_equal 6, pure(->(x) { x + 1 }).set_steps(3).app_both(pure(1).set_steps(2)).steps
    assert_equal 2, pure(->(x) { x + 1 }).set_steps(nil).app_both(pure(1).set_steps(2)).steps
    assert_equal 6, stack(sq(0, 1, 2), sq(3, 4)).steps
    assert_equal 3, stack(sq(0, 1, 2), sq(3, 4).set_steps(nil)).steps
    assert_equal 4, stack_left(sq(0, 1, 2, 3), sq(3, 4)).steps
    assert_equal 3, stack_right(sq(0, 1, 2), sq(3, 4)).steps
    assert_equal 6, sq(0, 1).ply(3).steps
    assert_nil sq(0, 1).set_steps(nil).ply(3).steps
    assert_equal 2, sq(0, 1).fast(3).steps
    assert_nil sq(0, 1).set_steps(nil).fast(3).steps
  end

  def test_stepcat
    assert_same_first sq(0, 1, 2, 3, 4, 5), stepcat(sq(0, 1, 2, 3), sq(4, 5))
    assert_same_first sq(1, 2, 3), stepcat(pure(1), pure(2), pure(3))
    assert_same_first stepcat(expand(3, "bd"), pure("rim")), stepcat(expand(3, "bd"), "rim")
  end

  def test_take_and_drop
    assert_same_first sq(0, 1), sq(0, 1, 2, 3, 4).take(2)
    assert_same_first sq(2, 3, 4), sq(0, 1, 2, 3, 4).drop(2)
    assert_same_first sq(3, 4), sq(0, 1, 2, 3, 4).take(-2)
    assert_same_first sq(0, 1, 2), sq(0, 1, 2, 3, 4).drop(-2)
    assert_same_first pure("a"), pure("a").drop(0)
    assert_same_first sq("a", "a"), pure("a").drop(sq(0, 0))
    (1..20).each { |i| assert_same_first sq(*Array.new(i, "a")), pure("a").drop(sq(*Array.new(i, 0))) }
  end

  def test_expand_and_step_join
    assert_same_first stepcat(sq(0, 1, 2, 3), sq(0, 1, 2, 3).expand(0.5)), sq(0, 1, 2, 3).expand(sq(1, 0.5))
    assert_same_first stepcat(sq(0, 1, 2, 3, 4), sq(0, 1, 2, 3, 4).expand(0.5)), sq(0, 1, 2, 3, 4).expand(sq(1, 0.5))
    assert_same_first stepcat(pure("a"), pure("b").set_steps(2)),
                      sq(pure(pure("a")), pure(pure("b").set_steps(2))).step_join
    assert_same_first stepcat(pure("a"), pure("b").set_steps(0.5)),
                      sq(pure(pure("a")), pure(pure("b").set_steps(0.5))).step_join
  end

  def test_signals
    assert_same_first sq(0, 0.25, 0.5, 0.75), saw.segment(4)
    assert_same_first sq(1, 0.75, 0.5, 0.25), isaw.segment(4)
    assert_same_first sq(0, 0, 1, 1), square.segment(4)
    assert_in_delta 0.5, sine.query_span(0, 0).first.value
  end

  def test_errors_in_one_layer_dont_break_the_stack
    bad = pure(1).fmap { raise "boom" }
    Cyclone.logger = Logger.new(File::NULL)
    assert_equal [2], stack(bad, pure(2)).first_cycle_values
  end
end
