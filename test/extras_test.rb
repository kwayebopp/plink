# frozen_string_literal: true

require "test_helper"

# Functions ported from Tidal (Sound.Tidal.UI) and Strudel's controls, with
# expected values worked out from their definitions.
class ExtrasTest < Minitest::Test
  include PatternAssertions

  # [onset, value] for each event starting in the first cycle.
  def onsets(pat) = pat.first_cycle.select(&:onset?).map { [it.whole.begin, it.value] }.sort_by { [it[0], it[1].to_s] }

  def test_echo_and_stut
    expected = [[0, { s: "bd", gain: 1.0 }], [1 / 8r, { s: "bd", gain: 0.5 }], [1 / 4r, { s: "bd", gain: 0.25 }]]
    assert_equal expected, onsets(s("bd").echo(3, 1 / 8r, 0.5))
    assert_equal expected, onsets(s("bd").stut(3, 0.5, 1 / 8r))
  end

  def test_ghost
    ghost = { s: "sn", gain: 0.7, end: 0.2, speed: 1.25 }
    assert_equal [[0, { s: "sn" }], [3 / 16r, ghost], [5 / 16r, ghost]], onsets(s("sn").ghost)
    assert_equal [[0, "a"], [3 / 8r, "A"], [5 / 8r, "A"]], onsets(pure("a").ghost_with(1 / 4r) { it.fmap(&:upcase) })
  end

  def test_chew_is_bite_with_speed
    pat = n("0 1 2 3").s("x")
    assert_equal(onsets(pat.bite(4, "0 [2 1]")).map(&:first), onsets(pat.chew(4, "0 [2 1]")).map(&:first))
    assert_equal([0.5, 1.0, 1.0], onsets(pat.chew(4, "0 [2 1]")).map { it[1][:speed] })
    assert_equal([2, 1], first_values(pat.chew(4, "[2 1]")).map { it[:n] })
  end

  def test_fix_unfix_contrast
    pat = n("0 1").s("bd sn")
    assert_equal [{ n: 0, s: "bd" }, { n: 1, s: "sn", speed: 2 }], first_values(pat.fix(s: "sn") { it.speed(2) })
    assert_equal [{ n: 0, s: "bd", speed: 2 }, { n: 1, s: "sn" }], first_values(pat.unfix({ s: "sn" }, lambda { |p|
      p.speed(2)
    }))
    assert_equal [{ n: 0, s: "bd", vowel: "a" }, { n: 1, s: "sn", crush: 3 }],
                 first_values(pat.contrast({ n: 1.0 }, ->(p) { p.crush(3) }, ->(p) { p.vowel("a") }))
    assert_equal [{ s: "bd" }, { s: "sn", speed: 2 }, { s: "hh" }],
                 first_values(s("bd sn hh").fix(ctrl(s: "<sn hh>")) { it.speed(2) }), "patterned match"
  end

  def test_sew_and_stitch
    assert_equal [[0, "a"], [1 / 4r, "a"], [1 / 2r, "b"]],
                 onsets(sequence("a", "a", "a", "a").sew("1 0", sequence("b", "b")))
    assert_equal [[0, "a"], [1 / 4r, "b"], [1 / 2r, "a"], [3 / 4r, "a"]], onsets(stitch("1 0 1 1", "a", "b"))
    assert_equal [[0, "x"], [1 / 2r, "y"]], onsets(sew("1 0", "x*2", "y*2"))
  end

  def test_rot
    abc = sequence("a", "b", "c")
    assert_equal %w[b c a], first_values(abc.rot(1))
    assert_equal %w[c a b], first_values(abc.rot(-1))
    assert_equal %w[b c a c a b], first_values(abc.rot("<1 2>").fast(2))
    assert_equal %w[b c a], first_values(sequence("a", silence, "b", "c").rot(1)), "gaps keep their place"
  end

  def test_rolled
    assert_equal [[0, { n: 0 }], [1 / 12r, { n: 4 }], [1 / 6r, { n: 7 }]], onsets(n("[0,4,7]").rolled)
    assert_equal [[0, { n: 7 }], [1 / 6r, { n: 4 }], [1 / 3r, { n: 0 }]], onsets(n("[0,4,7]").rolled_by(-0.5))
    assert_equal [0, 1 / 24r, 1 / 12r, 1 / 2r, 9 / 16r], onsets(n("[0,4,7] [2,5]").rolled).map(&:first)
    assert_equal(3, onsets(n("[0,4,7]").rolled_by(0)).count { it[0].zero? })
  end

  def test_quantise
    assert_equal [0, 0.25, 2], first_values(sequence(0.12, 0.37, 1.9).quantise(4))
    assert_equal [0, 2, 2, 0], first_values(sequence(0.5, 1.5, 2.5, -0.5).quantise(1)), "halves to even, like Tidal"
    assert_equal [0.5, 0], first_values(sequence(0.625, 0.125).quantise(4))
    assert_equal [0, 0, 1], first_values(sequence(0.12, 0.37, 1.9).qfloor(1))
    assert_equal [1, 1, 2], first_values(sequence(0.12, 0.37, 1.9).qceil(1))
  end

  def test_mirror_is_melodic_inversion
    notes = ->(pat) { first_values(pat).map { it[:n] || it[:note] } }
    assert_equal [0, -4, -7], notes.call(n("0 4 7").mirror), "C E G around C: C Ab F"
    assert_equal [14, 10, 7], notes.call(n("0 4 7").mirror(7)), "around G: D Bb G"
    assert_equal [14, 10, 7], notes.call(n("0 4 7").flip("g")), "flip is an alias; axis can be a note name"
    assert_equal [0, -4, -7, 14, 10, 7], notes.call(note("c e g").mirror("<c g>").fast(2)), "patterned axis"
    assert_equal [0, -3, -7], notes.call(n("0 2 4").mirror.scale(:major)), "before scale: diatonic inversion, C A F"
    assert_equal [-7, -4, 0], notes.call(n("0 4 7").mirror.rev), "retrograde inversion"
    assert_equal [{ s: "bd" }], first_values(s("bd").mirror), "no note: unchanged"
  end

  def test_negation_inverts_notes
    assert_equal [{ n: 0 }, { n: -4 }, { n: -7 }], first_values(-n("0 4 7"))
    assert_equal [-1, -2.5], first_values(-sequence(1, 2.5))
  end

  def test_euclid_off_rotates_left_like_tidal
    assert_equal [1 / 8r, 1 / 2r, 3 / 4r], onsets(s("x").euclid_off(3, 8, 2)).map(&:first)
    assert_equal onsets(s("x").euclid_off(3, 8, 2)), onsets(s("x").eoff(3, 8, 2))
    assert_empty first_values(s("x").euclid_off(3, 0, 1))
  end

  def test_euclid_full
    got = onsets(s("x").euclid_full(3, 8, s("y"))).map { it[1][:s] }.join
    assert_equal "xyyxyyxy", got
  end

  def test_aliases
    assert_same_first(s("x").some_cycles { it.fast(2) }, s("x").somecycles { it.fast(2) })
    assert_same_first randcat("a", "b")._late(1), cycle_choose("a", "b")._late(1)
  end

  def notes(pat) = onsets(pat).map { [it[0], it[1][:n]] }

  def test_arp_modes
    assert_equal [[0, 0], [1 / 3r, 4], [2 / 3r, 7]], notes(n("c'maj").arp("up"))
    assert_equal [[0, 7], [1 / 3r, 4], [2 / 3r, 0]], notes(n("c'maj").arp("down"))
    assert_equal [[0, 0], [1 / 4r, 11], [1 / 2r, 4], [3 / 4r, 7]], notes(n("c'maj7").arp("converge"))
    assert_equal [[0, 0], [1 / 8r, 4], [1 / 4r, 7], [3 / 8r, 4]], notes(n("c'maj e'min").arp("updown")).first(4)
    assert_equal [[0, 0], [1 / 4r, 7], [1 / 2r, 4], [3 / 4r, 7]], notes(n("c'maj").arp("pinkyup"))
  end

  def test_arp_indices
    assert_equal [[0, 0], [1 / 2r, 7]], notes(n("c'maj").arp("0 2"))
    assert_equal [[0, 0], [1 / 4r, 4], [1 / 2r, 0], [3 / 4r, 4]], notes(n("c'maj").arp("[0 1]*2"))
  end

  def values(pat) = onsets(pat).map { [it[0], it[1].is_a?(Hash) ? it[1].values.first : it[1]] }

  def test_within_follows_tidal
    assert_equal [[0, "a"], [1 / 8r, "b"], [1 / 4r, "c"], [3 / 8r, "d"], [1 / 2r, "c"], [3 / 4r, "d"]],
                 values(s("a b c d").within(0, 0.5, fast(2)))
    assert_equal [[0, 0], [1 / 4r, 11], [1 / 2r, 12], [3 / 4r, 3]], values(n("0 1 2 3").within(0.25, 0.75, add(10)))
  end

  def test_within_zooms_like_tidals_within_prime
    assert_equal [[0, "a"], [1 / 8r, "b"], [1 / 4r, "a"], [3 / 8r, "b"], [1 / 2r, "c"], [3 / 4r, "d"]],
                 values(s("a b c d").within_(0, 0.5, fast(2)))
  end

  def test_within_split_follows_strudel
    assert_equal [[0, "a"], [1 / 8r, "b"], [1 / 4r, "c"], [1 / 2r, "a"], [5 / 8r, "b"], [3 / 4r, "c"], [3 / 4r, "d"]],
                 values(s("a b c d").within_split(0, 0.5, fast(2)))
    assert_equal [[0, 0], [1 / 4r, 11], [1 / 2r, 12], [3 / 4r, 13]],
                 values(n("0 1 2 3").within_split(0.25, 0.75, add(10)))
  end
end
