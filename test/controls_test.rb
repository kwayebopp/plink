# frozen_string_literal: true

require "test_helper"

class ControlsTest < Minitest::Test
  def test_sound_with_sample_number
    assert_equal [{ s: "bd" }, { s: "sn", n: 3 }], first_values(s("bd sn:3"))
    assert_equal [{ s: "bd", n: 2 }], first_values(sound("bd:2"))
  end

  def test_chained_controls_take_structure_from_the_left
    pat = s("bd*4").n("0 .. 3").room(0.3)
    assert_equal([0, 1, 2, 3], first_values(pat).map { it[:n] })
    assert_equal [[0.3, "bd"]], first_values(pat).map { it.values_at(:room, :s) }.uniq
  end

  def test_aliases
    assert_equal [{ s: "bd", cutoff: 300, hcutoff: 200 }], first_values(s("bd").lpf(300).hpf(200))
  end

  def test_keyword_form
    pat = ctrl(s: "bd*2 sn", speed: "1 2", room: 0.3)
    assert_equal [{ s: "bd", speed: 1, room: 0.3 }, { s: "bd", speed: 1, room: 0.3 }, { s: "sn", speed: 2, room: 0.3 }],
                 first_values(pat)
  end

  def test_rshift_merges_like_tidal_hash
    assert_equal [{ s: "bd", n: 1 }, { s: "sn", n: 1 }], first_values(s("bd sn") >> n(1))
  end

  def test_values_to_controls_without_arguments
    assert_equal [{ s: "a" }, { s: "b" }], first_values(mini("a b").s)
  end

  def test_note_names
    assert_equal([0, 9, -8, 1, 3], first_values(note("c a5 e4 cs eb")).map { it[:note] })
    assert_equal 12, Plink::Tonal.note_num("c6")
  end

  def test_chords_stack
    assert_equal([0, 4, 7, 4, 7, 11], first_values(n("c'maj e'min")).map { it[:n] })
    assert_equal [4, 7, 12], Plink::Tonal.chord("c'maj'i")
    assert_equal [0, 4, 7, 12, 16], Plink::Tonal.chord("c'maj'5")
  end

  def test_chords_drop_a_voice
    {
      "f4'm9'd2" => [-9, -7, -4, 0, 7], "ef4'13'no1'no5'no11'd1" => [-5, 0, 1, 5],
      "c'maj'd1" => [-5, 0, 4], "c'm69'd1" => [0, 2, 3, 7, 9],
      "c'maj'i'd1" => [0, 4, 7], "c'maj'd0" => [0, 4, 7], "c'maj'd4" => [0, 4, 7]
    }.each { |name, notes| assert_equal notes, Plink::Tonal.chord(name), name }
  end

  def test_chords_leave_out_an_interval
    {
      "f4'm9'no1" => [-4, 0, 3, 7], "f4'm9'i'no1" => [-4, 0, 3, 7],
      "c'maj'5'no1" => [4, 7, 16], "c'maj'd1'no5" => [0, 4],
      "c'dim7'no7" => [0, 3, 6], "c'dim7'no6" => [0, 3, 6, 9], "c'six'no6" => [0, 4, 7],
      "c'7f5'no5" => [0, 4, 10], "c'7f9'no9" => [0, 4, 7, 10],
      "c'maj'no7" => [0, 4, 7], "c'one'no1" => [0]
    }.each { |name, notes| assert_equal notes, Plink::Tonal.chord(name), name }
  end

  def test_chord_modifiers_in_mini_notation
    notes = note("ef4'13'no1'no5'no11'd1 f4'm9'd2").first_cycle.map { it.value[:note] }
    assert_equal [-5, 0, 1, 5, -9, -7, -4, 0, 7], notes
  end

  def test_numbers_transpose_control_maps
    assert_equal [{ n: 12 }, { n: 16 }], first_values(n("0 4") + 12)
    assert_equal [{ s: "x", note: 7 }], first_values(note(0).s("x") + 7)
    assert_equal [{ n: 1, speed: 4 }], first_values(n(1) + ctrl(speed: 4))
  end

  def test_scale
    assert_equal([0, 3, 7, 12], first_values(n("0 2 4 7").scale(:minor)).map { it[:n] })
    assert_equal([4, 7, 11, 16], first_values(n("0 2 4 7").scale("e:dorian")).map { it[:n] })
    assert_equal [0, 2, 4], first_values(mini("0 1 2").scale(:major))
  end

  def test_patterned_control_values
    gains = first_values(s("hh*4").gain(saw.range(0, 1))).map { it[:gain] }
    assert_equal [0.0, 0.25, 0.5, 0.75], gains
  end
end

class NamingTest < Minitest::Test
  OBJECT_METHODS = Object.instance_methods + Object.private_instance_methods

  def test_no_unexpected_shadowing_of_object_methods
    names = Plink::Controls.all.keys + Plink.registry.flat_map { |k, v| [k, *v[:aliases]] }
    assert_equal %i[extend loop].sort, (names & OBJECT_METHODS).sort
  end

  def test_extend_still_works_for_modules
    mod = Module.new { def hi = :hi }
    assert_equal :hi, pure(1).extend(mod).hi
    assert_same_first fastcat(1, 2).fast(2), fastcat(1, 2).extend(2)
  end

  # keepif (struct, mask, euclid) filters control patterns without merging
  # the boolean into them.
  def test_struct_mask_euclid_on_control_patterns
    assert_equal [{ s: "bd" }] * 3, first_values(s("bd").euclid(3, 8))
    assert_equal([0, 3 / 8r, 3 / 4r], s("bd").euclid(3, 8).first_cycle.map { it.whole.begin })
    assert_equal [{ s: "bd" }] * 2, first_values(s("bd").mask("1 0 1"))
    assert_equal [{ s: "bd" }] * 2, first_values(s("bd").struct("x ~ x"))
    assert_equal [{ s: "bd" }] * 2, first_values(s("bd").struct(sequence(true, false, true)))
  end
end
