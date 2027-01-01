# frozen_string_literal: true

require "test_helper"
require "plink/repl"

class MixerTest < Minitest::Test
  include Plink::DSL

  def setup
    @events = []
    @sched = Plink::Scheduler.new(outputs: [@events.method(:<<)], lookahead: 1.0, latency: 0.0)
  end

  # What the outputs get for one event with this value, after the strip.
  def sent(value, **settings) = Plink::Mixer.apply(Plink::Mixer::DEFAULTS.merge(settings), value)

  # The values sent for the start of cycle 0.
  def tick
    @events.clear
    @sched.clock.reset_cycles
    @sched.instance_variable_set(:@last_cycle, 0)
    @sched.tick(@sched.clock.time_at(0))
    @events.to_h { [it.id, it.value] }
  end

  def test_level
    assert_equal({ s: "bd", gain: 0.5 }, sent({ s: "bd" }, level: 0.5))
    assert_equal({ s: "bd", gain: 0.4 }, sent({ s: "bd", gain: 0.8 }, level: 0.5))
    assert_equal({ s: "bd", gain: 0.5 }, sent("bd", level: 0.5), "a plain name is a sound")
    assert_equal({ gain: 0.5 }, sent({ gain: [1, 2] }, level: 0.5), "SuperDirt gets the first of a list")
    assert_equal({ gain: "x" }, sent({ gain: "x" }, level: 0.5))
    assert_nil sent({ s: "bd" }, level: 0)
  end

  def test_filter_replaces_the_patterns_own
    assert_equal({ djf: 0.25 }, sent({ djf: 0.9 }, filter: -0.5))
    assert_equal({ djf: 1.0 }, sent({}, filter: 1))
    assert_equal({ djf: 0.9, gain: 2 }, sent({ djf: 0.9, gain: 1 }, filter: 0, level: 2))
  end

  def test_sends
    assert_equal({ room: 0.25, size: 0.7 }, sent({}, reverb: 0.25))
    assert_equal({ room: 1, size: 0.3 }, sent({ room: 0.75, size: 0.3 }, reverb: 0.5))
    assert_equal({ delay: 0.25, delaytime: 0.1875, lock: 1, delayfeedback: 0.5 }, sent({}, delay: 0.25))
    own = { delay: 0.25, delaytime: 0.3, delayfeedback: 0.2 }
    assert_equal own.merge(delay: 0.5), sent(own, delay: 0.25), "its own time isn't locked to cycles"
  end

  def test_an_untouched_strip_changes_nothing
    value = { s: "bd", gain: 0.8 }
    assert_same value, sent(value)
    assert_equal 5, sent(5, level: 0.5), "what can't be played is left for the output to report"
  end

  def test_settings_are_clamped_and_checked
    strip = @sched.mix(:d1, level: 9, filter: -3, reverb: 1/4r, delay: -1)
    assert_equal({ level: 1.5, filter: -1, reverb: 0.25, delay: 0 }, strip)
    ["1", nil, true, Float::NAN, Float::INFINITY].each do |bad|
      error = assert_raises(ArgumentError) { @sched.mix(:d1, reverb: 1, level: bad) }
      assert_match(/level must be a number/, error.message)
    end
    assert_match(/no setting vol/, assert_raises(ArgumentError) { @sched.mix(:d1, vol: 1) }.message)
    assert_equal strip, @sched.mix(:d1), "a refused change changes nothing"
  end

  def test_mix_sets_only_what_is_given
    @sched.mix(:d1, level: 0.5)
    assert_equal({ level: 0.5, filter: 0.5, reverb: 0, delay: 0 }, @sched.mix("d1", filter: 0.5))
    assert_equal Plink::Mixer::DEFAULTS, @sched.mix(:d2)
    assert_equal Plink::Mixer::DEFAULTS.merge(delay: 1), @sched.mix(:d1, reset: true, delay: 1)
    assert_equal Plink::Mixer::DEFAULTS, @sched.mix(:d1, reset: true)
  end

  def test_strips_apply_to_their_slot_and_outlast_patterns
    @sched.mix(:d1, level: 0.5)
    @sched.set(:d1, s("bd"))
    @sched.set(:d2, s("sn"))
    @sched.set(:once_x, s("cp"))
    expected = { d1: { s: "bd", gain: 0.5 }, d2: { s: "sn" }, once_x: { s: "cp" } }
    assert_equal expected, tick
    @sched.hush
    @sched.unhush
    @sched.mute(:d1)
    @sched.unmute(:d1)
    @sched.set(:d1, s("hh"))
    assert_equal({ s: "hh", gain: 0.5 }, tick[:d1])
    @sched.mix(:d1, level: 0)
    assert_equal %i[d2 once_x], tick.keys
  end

  def test_what_a_mixer_shows
    @sched.mix(:d1, level: 0.5)
    assert_empty @sched.mixer, "only slots with a pattern"
    @sched.set(:d1, s("bd"))
    @sched.set(:once_x, s("cp"))
    @sched.mute(:d1)
    @sched.solo_only(:d1)
    assert_equal [{ slot: "d1", muted: true, solo: true, level: 0.5, filter: 0, reverb: 0, delay: 0 }], @sched.mixer
  end

  def test_slots_come_in_order
    %i[bass d10 acid d2 d1].each { @sched.set(it, s("bd")) }
    assert_equal(%w[d1 d2 d10 acid bass], @sched.mixer.map { it[:slot] })
  end

  def test_watchers_hear_of_every_change
    count = 0
    handler = @sched.watch { count += 1 }
    changes = [-> { @sched.set(:d1, s("bd")) }, -> { @sched.mix(:d1, level: 1) }, -> { @sched.mute(:d1) },
               -> { @sched.unmute(:d1) }, -> { @sched.solo(:d1) }, -> { @sched.solo_only }, -> { @sched.hush },
               -> { @sched.unhush }, -> { @sched.remove(:d1) }]
    changes.each_with_index { |change, i| change.call && assert_equal(i + 1, count) }
    assert_equal changes.size, count
    @sched.mix(:d1)
    assert_equal changes.size, count, "reading isn't a change"
    @sched.unwatch(handler)
    @sched.hush
    assert_equal changes.size, count
  end

  def test_the_command
    Plink::REPL.scheduler = @sched
    live = Plink::REPL.install(Object.new, strings: false)
    assert_equal({ level: 0.8, filter: -0.4, reverb: 0, delay: 0 }, live.mix(:d1, level: 0.8, filter: -0.4))
    assert_in_delta 0.8, live.mix(:d1)[:level]
    assert_equal 1, live.mix(:d1, reset: true)[:level]
  ensure
    Plink::REPL.scheduler = nil
  end
end
