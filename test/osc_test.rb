# frozen_string_literal: true

require "test_helper"
require "stringio"

class OSCTest < Minitest::Test
  OSC = Plink::OSC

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
  class FakeClock < Plink::Clock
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
    @sched = Plink::Scheduler.new(clock: @clock, lookahead: 0.0, latency: 0.0, outputs: [@events.method(:<<)])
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

  def test_stall_skips_missed_events_instead_of_sending_a_late_burst
    @sched.latency = 0.2
    @sched.set(:d1, s("hh*8"))
    log = capture_log do
      @sched.tick(0.0)
      run_for(1.0)
      sent = @events.size
      @clock.t += 1.5 # stall
      @sched.tick(@clock.t)
      run_for(1.0)
      wall = ::Time.now.to_f - @clock.now
      after = @events[sent..]
      assert(after.all? { it.time >= @clock.time_at(it.cycle) + wall + 0.2 - 1e-6 })
      assert(after.none? { it.cycle < 2.5 }, "nothing from the stalled span")
      assert_operator after.size, :>=, 7
    end
    assert_equal ["clock fell behind by 1.5 s; skipped the missed events"], log
  end

  def test_small_lag_is_not_skipped
    @sched.latency = 0.2
    @sched.set(:d1, s("hh*8"))
    log = capture_log do
      @sched.tick(0.0)
      @clock.t += 0.15
      @sched.tick(@clock.t)
    end
    assert_empty log
    assert_equal [0.0, 0.125], @events.map(&:cycle)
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

  # Plays +sound+ until cycle +from+, then raises: passes the check at set
  # time, fails while playing.
  def bomb(sound, from: 1)
    Plink::Pattern.new { |st| st.span.begin >= from ? raise("boom") : s(sound).query(st) }
  end

  def capture_log
    old = Plink.instance_variable_get(:@logger)
    out = StringIO.new
    Plink.logger = Logger.new(out).tap { |l| l.formatter = proc { |*, m| "#{m}\n" } }
    yield
    out.string.lines.map(&:chomp)
  ensure
    Plink.logger = old
  end

  def sounds_by_cycle(id = :d1) = @events.select { it.id == id }.map { [it.cycle, it.value[:s]] }

  def test_pattern_failing_later_falls_back_to_previous_one_without_a_gap
    log = capture_log do
      @sched.set(:d1, s("bd"))
      @sched.set(:d1, bomb("sn"))
      @sched.set(:d2, s("hh"))
      @sched.tick(0.0)
      run_for(3.0)
    end
    assert_equal [[0.0, "sn"], [1.0, "bd"], [2.0, "bd"]], sounds_by_cycle(:d1)
    assert_equal [[0.0, "hh"], [1.0, "hh"], [2.0, "hh"]], sounds_by_cycle(:d2), "other slots are untouched"
    assert_equal ["d1 failed: RuntimeError: boom; back to its previous pattern"], log
  end

  # Non-StandardErrors: none may kill the scheduler thread or quit Ruby.
  FATAL = {
    "SystemStackError" => -> { (deep = ->(n) { deep.call(n + 1) }).call(0) },
    "NotImplementedError" => -> { raise NotImplementedError, "nope" },
    "SystemExit" => -> { exit }
  }.freeze

  def test_non_standard_errors_while_playing_fall_back
    FATAL.each do |name, raiser|
      setup
      log = capture_log do
        @sched.set(:d1, s("bd"))
        @sched.set(:d1, Plink::Pattern.new { |st| st.span.begin >= 1 ? raiser.call : s("sn").query(st) })
        @sched.tick(0.0)
        run_for(3.0)
      end
      assert_equal [[0.0, "sn"], [1.0, "bd"], [2.0, "bd"]], sounds_by_cycle, name
      assert_match(/\Ad1 failed: #{name}/, log.first, name)
    end
  end

  def test_non_standard_errors_at_set_time_are_rejected
    @sched.set(:d1, s("bd"))
    FATAL.each do |name, raiser|
      err = assert_raises(Plink::Scheduler::PatternError, name) { @sched.set(:d1, Plink::Pattern.new { raiser.call }) }
      assert_match(/\A#{name}/, err.message)
    end
    assert_equal [{ s: "bd" }], first_values(@sched.slots[:d1].pattern)
  end

  def test_scheduler_thread_survives_a_fatal_pattern
    capture_log do
      @sched.set(:d1, Plink::Pattern.new { |st| st.span.begin >= 1 ? exit : s("sn").query(st) })
      @sched.interval = 0.01
      @sched.clock.cps = 50.0
      @sched.start
      sleep 0.3
      assert @sched.playing?
      assert @sched.instance_variable_get(:@thread).alive?
    end
  ensure
    @sched.stop
  end

  def test_falls_back_through_several_failing_patterns
    capture_log do
      @sched.set(:d1, s("bd"))
      @sched.set(:d1, bomb("sn", from: 2))
      @sched.set(:d1, bomb("cp", from: 1))
      @sched.tick(0.0)
      run_for(3.0)
    end
    assert_equal [[0.0, "cp"], [1.0, "sn"], [2.0, "bd"]], sounds_by_cycle
  end

  def test_slot_with_no_earlier_pattern_stops
    log = capture_log do
      @sched.set(:d1, bomb("sn"))
      @sched.tick(0.0)
      run_for(3.0)
    end
    assert_equal [[0.0, "sn"]], sounds_by_cycle
    refute @sched.slots.key?(:d1)
    assert_equal ["d1 stopped: RuntimeError: boom"], log
  end

  def test_hush_and_remove_clear_history
    capture_log do
      @sched.set(:d1, s("bd"))
      @sched.hush
      @sched.set(:d1, bomb("sn"))
      @sched.set(:d2, s("bd"))
      @sched.remove(:d2)
      @sched.set(:d2, bomb("cp"))
      @sched.tick(0.0)
      run_for(2.0)
    end
    assert_empty @sched.slots
  end

  def test_unhush_restores_what_hush_silenced
    @sched.set(:d1, s("bd"))
    @sched.set(:d1, s("cp"))
    @sched.set(:d2, s("hh"))
    @sched.solo(:d1)
    @sched.hush
    @sched.hush # a second hush keeps the first snapshot
    @sched.set(:d2, s("sd"))
    @sched.set(:d3, s("bd"))
    assert @sched.unhush
    assert_equal %i[d1 d2 d3], @sched.slots.keys.sort
    assert_equal [{ s: "sd" }], first_values(@sched.slots[:d2].pattern), "played since the hush: keeps its new pattern"
    assert_equal [{ s: "cp" }], first_values(@sched.slots[:d1].pattern)
    assert_equal 1, @sched.slots[:d1].history.size, "history comes back too"
    assert_equal [:d1], @sched.instance_variable_get(:@solo)
    refute @sched.unhush, "nothing left to restore"
  end

  def test_unhush_keeps_a_solo_set_since
    @sched.set(:d1, s("bd"))
    @sched.solo(:d1)
    @sched.hush
    @sched.set(:d2, s("hh"))
    @sched.solo(:d2)
    @sched.unhush
    assert_equal [:d2], @sched.instance_variable_get(:@solo)
  end

  def test_check_times_out_on_a_pattern_that_hangs
    @sched.set(:d1, s("bd"))
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    err = assert_raises(Plink::Scheduler::PatternError) { @sched.set(:d1, Plink::Pattern.new { sleep }) }
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 1.5
    assert_equal "took longer than 1000 ms to compute cycle 0; is the pattern too heavy?", err.message
    assert_equal [{ s: "bd" }], first_values(@sched.slots[:d1].pattern)
  end

  def test_history_keeps_the_last_eight
    10.times { @sched.set(:d1, s("x#{it}")) }
    assert_equal((1..8).map { "x#{it}" }, @sched.slots[:d1].history.map { it.first_cycle.first.value[:s] })
  end

  def test_superdirt_params
    ev = Plink::Scheduler::Event.new(id: :d1, hap: s("bd:3").first_cycle.first, cycle: 0.0, cps: 0.5,
                                     delta: 2.0, time: 0.0)
    params = Plink::SuperDirt.params(ev)
    assert_equal({ "_id_" => "d1", "cps" => 0.5, "cycle" => 0.0, "delta" => 2.0, "orbit" => 0, "s" => "bd", "n" => 3 },
                 params.each_slice(2).to_h)
  end

  def test_each_slot_has_its_own_orbit
    orbit = lambda do |id, pat|
      ev = Plink::Scheduler::Event.new(id:, hap: pat.first_cycle.first, cycle: 0.0, cps: 0.5, delta: 2.0, time: 0.0)
      params = Plink::SuperDirt.params(ev).each_slice(2)
      assert_operator params.count { |k, _| k == "orbit" }, :<=, 1
      params.to_h["orbit"]
    end
    assert_equal([0, 1, 11], %i[d1 d2 d12].map { orbit.call(it, s("bd")) })
    assert_equal 1, orbit.call("d2", Plink.reify("bd"))
    assert_equal([nil] * 4, %w[d13 d16 bass once_3].map { orbit.call(it, s("bd")) })
    assert_equal 0, orbit.call(:d2, s("bd").orbit(0))
    assert_equal 5, orbit.call(:bass, s("bd").orbit(5))
  end

  def test_end_to_end_udp
    server = UDPSocket.new
    server.bind("127.0.0.1", 0)
    port = server.addr[1]
    sched = Plink::Scheduler.new(clock: Plink::Clock.new(cps: 1.0), latency: 0.05,
                                 outputs: [Plink::SuperDirt.new(port:)])
    sched.set(:d1, s("bd*4"))
    sched.start
    sleep 1.05
    sched.stop
    bundles = []
    loop { bundles << server.recvfrom_nonblock(65_536).first }
  rescue IO::WaitReadable
    decoded = bundles.map { Plink::OSC.decode_bundle(it) }
    assert_includes 4..6, decoded.size
    times = decoded.map(&:first)
    assert_equal times.sort, times
    assert(decoded.all? { |_, msgs| msgs.first[0] == "/dirt/play" && msgs.first[1].each_slice(2).to_h["s"] == "bd" })
  ensure
    server&.close
  end
end
