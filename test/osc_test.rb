# frozen_string_literal: true

require "test_helper"

class OSCTest < Minitest::Test
  OSC = Cyclone::OSC

  def test_string_padding
    assert_equal "abc\0".b, OSC.string("abc")
    assert_equal "abcd\0\0\0\0".b, OSC.string("abcd")
  end

  def test_message_bytes
    # Hand-computed: "/a\0\0" ",if\0" int 1, float 0.5
    expected = "/a\0\0,if\0".b + [1].pack("l>") + [0.5].pack("g")
    assert_equal expected, OSC.message("/a", 1, 0.5)
  end

  def test_message_round_trip
    m = OSC.message("/dirt/play", "s", "bd", "n", 3, "speed", 1.5, "on", true, "x", nil)
    assert_equal ["/dirt/play", ["s", "bd", "n", 3, "speed", 1.5, "on", true, "x", nil]], OSC.decode_message(m)
  end

  def test_bundle_timetag
    b = OSC.bundle(1_700_000_000.5, OSC.message("/x", 1))
    assert b.start_with?("#bundle\0")
    secs, frac = b[8, 8].unpack("NN")
    assert_equal 1_700_000_000 + OSC::NTP_EPOCH_OFFSET, secs
    assert_equal 2**31, frac
    time, msgs = OSC.decode_bundle(b)
    assert_in_delta 1_700_000_000.5, time, 1e-6
    assert_equal [["/x", [1]]], msgs
  end
end

class SchedulerTest < Minitest::Test
  class FakeClock < Cyclone::Clock
    attr_accessor :t

    def initialize(cps: 1.0)
      @t = 0.0
      super
    end

    def now = @t
  end

  def setup
    @events = []
    @clock = FakeClock.new(cps: 1.0)
    @sched = Cyclone::Scheduler.new(clock: @clock, lookahead: 0.0, latency: 0.0, outputs: [@events.method(:<<)])
  end

  def run_for(seconds, step = 0.05)
    (seconds / step).round.times do
      @clock.t += step
      @sched.tick(@clock.t)
    end
  end

  def test_schedules_onsets_once_each
    @sched.set(:d1, s("bd*4"))
    @sched.tick(0.0)
    run_for(2.0)
    assert_equal 8, @events.size
    assert_equal [0.0, 0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75], @events.map(&:cycle)
    assert_equal [[Rational(1, 4), :d1]], @events.map { [it.delta.rationalize(0.0001), it.id] }.uniq
  end

  def test_cps_changes_keep_position
    @sched.set(:d1, s("bd"))
    @sched.tick(0.0)
    run_for(1.0)
    @sched.cps = 2.0
    run_for(1.0)
    assert_equal [0.0, 1.0, 2.0], @events.map(&:cycle)
    run_for(0.05)
    assert_equal 3.0, @events.last.cycle
    assert_in_delta 0.5, @events.last.delta
  end

  def test_mute_solo_hush
    @sched.set(:d1, s("bd"))
    @sched.set(:d2, s("sn"))
    @sched.tick(0.0)
    @sched.mute(:d2)
    run_for(1.0)
    assert_equal ["bd"], @events.map { it.value[:s] }.uniq
    @events.clear
    @sched.unmute(:d2)
    @sched.solo(:d2)
    run_for(1.0)
    assert_equal ["sn"], @events.map { it.value[:s] }.uniq
    @sched.hush
    @events.clear
    run_for(1.0)
    assert_empty @events
  end

  def test_bad_pattern_is_rejected_at_set_time
    @sched.set(:d1, s("bd"))
    assert_raises(RuntimeError) { @sched.set(:d1, s("bd").fmap { raise "nope" }) }
    @sched.tick(0.0)
    run_for(1.0)
    assert_equal ["bd"], @events.map { it.value[:s] }.uniq
  end

  def test_runtime_error_falls_back_to_last_good_pattern
    Cyclone.logger = Logger.new(File::NULL)
    @sched.set(:d1, s("bd"))
    late_bomb = Cyclone::Pattern.new { |st| st.span.begin >= 1 ? raise("boom") : s("sn").query(st) }
    @sched.slots[:d1].pattern = late_bomb
    @sched.tick(0.0)
    run_for(3.0)
    assert_includes @events.map { it.value[:s] }, "bd"
  end

  def test_superdirt_params
    ev = Cyclone::Scheduler::Event.new(id: :d1, hap: s("bd:3").first_cycle.first, cycle: 0.0, cps: 0.5,
                                       delta: 2.0, time: 0.0)
    params = Cyclone::SuperDirt.params(ev)
    assert_equal({ "_id_" => "d1", "cps" => 0.5, "cycle" => 0.0, "delta" => 2.0, "s" => "bd", "n" => 3 },
                 params.each_slice(2).to_h)
  end

  def test_end_to_end_udp
    server = UDPSocket.new
    server.bind("127.0.0.1", 0)
    port = server.addr[1]
    sched = Cyclone::Scheduler.new(clock: Cyclone::Clock.new(cps: 1.0), latency: 0.05,
                                   outputs: [Cyclone::SuperDirt.new(port:)])
    sched.set(:d1, s("bd*4"))
    sched.start
    sleep 1.05
    sched.stop
    bundles = []
    loop { bundles << server.recvfrom_nonblock(65_536).first }
  rescue IO::WaitReadable
    decoded = bundles.map { Cyclone::OSC.decode_bundle(it) }
    assert_includes 4..6, decoded.size
    times = decoded.map(&:first)
    assert_equal times.sort, times
    assert(decoded.all? { |_, msgs| msgs.first[0] == "/dirt/play" && msgs.first[1].each_slice(2).to_h["s"] == "bd" })
  ensure
    server&.close
  end
end
