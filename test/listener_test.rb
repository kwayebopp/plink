# frozen_string_literal: true

require "test_helper"
require "plink/listener"
require "tmpdir"
require "timeout"

class ListenerTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
    @old_logger = Plink.logger
    Plink.logger = Logger.new(IO::NULL)
    @sched = Plink::REPL.scheduler = Plink::Scheduler.new(outputs: [])
    Plink::REPL.install(strings: false)
    @listener = Plink::Listener.new(port: 0, token: "secret", dir: @dir, timeout: 0.5).start
    @socks = []
  end

  def teardown
    @socks.each(&:close)
    @listener.stop
    @sched.stop
    Plink::REPL.scheduler = nil
    Plink.logger = @old_logger
    FileUtils.remove_entry(@dir)
  end

  def client(token: "secret")
    sock = TCPSocket.new("127.0.0.1", @listener.port)
    @socks << sock
    ask(sock, token:) if token
    sock
  end

  # The next message. Events that came before a reply are kept for later.
  def receive(sock) = early(sock).shift || read(sock)

  def read(sock) = Timeout.timeout(5) { sock.gets&.then { JSON.parse(it) } }
  def early(sock) = (@early ||= Hash.new { |h, k| h[k] = [] })[sock]

  def ask(sock, **req)
    sock.puts(JSON.generate(req))
    while (msg = read(sock))
      return msg unless msg.key?("event")

      early(sock) << msg
    end
  end

  # REPL.report prints errors; keep them out of the test output.
  def run_code(code, sock: client, **)
    reply = nil
    capture_io { reply = ask(sock, eval: code, **) }
    reply
  end

  def test_eval_plays_a_slot
    reply = run_code('d1 s("bd sn")', id: 7, gen: 3)
    assert_equal [7, true, ["d1"], 3], reply.values_at("id", "ok", "slots", "gen")
    assert_match(/\Ad1 ▶ /, reply["value"])
    assert_equal [:d1], @sched.slots.keys
  end

  def test_commands_that_play_no_slot
    sock = client
    assert_equal ["0.75", []], run_code("cps 0.75", sock:).values_at("value", "slots")
    assert_equal [":once", []], run_code('once s("cp")', sock:).values_at("value", "slots")
    assert_equal [":hushed", []], run_code("hush", sock:).values_at("value", "slots")
  end

  # d1 reports its own errors and the code goes on; an error outside d1 ends it.
  def test_every_error_is_reported_with_its_line
    reply = run_code(<<~RUBY, source: "set.rb", line: 10)
      d1 s("bd")
      d2 s("bd").fmap { raise "boom" }
      d3 s("sn")
      d4 s("bd [")
      d5 s("hh")
    RUBY
    assert_equal [false, %w[d1 d3]], reply.values_at("ok", "slots")
    assert_equal([["d2", 11], [nil, 13]], reply["errors"].map { it.values_at("slot", "line") })
    assert_match(/\Amini: expected a step/, reply["errors"].last["message"])
  end

  def test_syntax_error_has_its_line
    reply = run_code("d1 s(\"bd\")\nd2 s(", source: "set.rb", line: 4)
    assert_equal 5, reply["errors"].first["line"]
    assert_empty reply["slots"]
  end

  def test_replies_always_have_every_field
    fields = %w[ok slots value output gen error errors]
    good = run_code("1")
    assert_equal fields, good.keys
    assert_equal [nil, nil, []], good.values_at("gen", "error", "errors")
    bad = run_code("d1 s(\"bd\").fmap { raise \"boom\" }\n5")
    assert_equal fields, bad.keys
    assert_nil bad["value"]
    assert_equal fields, ask(client, eval: 1).keys
  end

  def test_positions_are_in_error_but_not_in_messages
    reply = run_code("nope", source: "set.rb", line: 4)
    assert_match(/\Aset.rb:5: NameError: /, reply["error"])
    assert_match(/\ANameError: /, reply["errors"].first["message"])
    reply = run_code("d1 s(", source: "set.rb", line: 4)
    assert_match(/\Aset.rb:5: SyntaxError: syntax error/, reply["error"])
    refute_match(/set.rb/, reply["errors"].first["message"])
    assert_match(/\Aeditor:1: /, run_code("nope")["error"])
  end

  def test_long_text_is_cut
    reply = run_code('puts "é" * 20_000; "y" * 5000')
    assert_equal [2001, 10_001], [reply["value"].size, reply["output"].size]
    assert_equal %w[… …], [reply["value"][-1], reply["output"][-1]]
  end

  def test_stopped_code_still_reports_what_it_did
    reply = run_code("d1 s(\"bd\")\nputs 1\nloop { sleep 0.01 }")
    assert_equal [false, ["d1"], "1\n"], reply.values_at("ok", "slots", "output")
  end

  def test_a_failed_replacement_keeps_the_old_pattern
    sock = client
    run_code('d1 s("bd")', sock:)
    message = run_code('d1 s("bd").fmap { raise "boom" }', sock:)["errors"].first["message"]
    assert_equal "d1: RuntimeError: boom\n(previous pattern kept playing)", message
  end

  def test_locals_last_and_printing_goes_in_the_reply
    sock = client
    run_code("listener_test_x = 5", sock:)
    assert_equal %W[6\n nil], run_code("puts listener_test_x + 1", sock:).values_at("output", "value")
  end

  def test_accented_text
    sock = client
    assert_equal ["é".inspect, "é\n"], run_code('puts "é"; "é"', sock:).values_at("value", "output")
    assert_equal "editor:1: d1: RuntimeError: é", run_code('d1 s("bd").fmap { raise "é" }', sock:)["error"]
  end

  def test_exit_and_endless_code_dont_stop_plink
    sock = client
    assert_match(/exit doesn't quit/, run_code("exit", sock:)["error"])
    assert_match(/still running after 0.5 s/, run_code("loop { sleep 0.01 }", sock:)["error"])
    assert_equal "2", run_code("1 + 1", sock:)["value"]
  end

  def test_late_failures_reach_every_client
    socks = [client, client]
    @sched.set(:d1, Plink.reify("bd"))
    @sched.set(:d1, Plink.reify("sn").with_haps { |haps, st| st.span.begin >= 1 ? raise("late") : haps })
    @sched.tick(@sched.clock.now + 5)
    socks.each do |sock|
      assert_equal({ "event" => "failed", "slot" => "d1",
                     "message" => "RuntimeError: late; back to its previous pattern" }, receive(sock))
    end
  end

  def highlights(editor, code, **)
    ask(editor, op: "highlights", on: true)
    run_code(code, sock: editor, **)
    receive(editor)
  end

  def test_highlights
    got = highlights(client, 'd1 s("bd*16").color("red").legato(2)', source: "set.rb", line: 6, gen: 3)
    assert_equal %w[highlight d1 red], got.values_at("event", "slot", "color")
    assert_includes got["ranges"], ["set.rb", 3, 6, 6, 8]
    assert_equal got["ranges"].uniq, got["ranges"]
    assert_in_delta Time.now.to_f + 0.2, got["time"], 0.3
    assert_in_delta 0.25, got["dur"]
  end

  def test_highlights_follow_nudge
    got = highlights(client, 'd1 s("bd*16").nudge(5)', gen: 1)
    assert_in_delta Time.now.to_f + 5.2, got["time"], 0.3
  end

  def test_highlights_of_once_have_no_slot
    got = highlights(client, 'cps 4; once s("bd*4")', gen: 1)
    assert_equal ["highlight", nil, nil], got.values_at("event", "slot", "color")
  end

  # The warning comes last, so nothing came before it.
  def assert_nothing_sent(sock)
    sleep 0.2
    Plink.notify(:warning, nil, "last")
    assert_equal "warning", receive(sock)["event"]
  end

  def test_no_highlights_unless_asked_or_without_a_gen
    log = client
    editor = client
    ask(editor, op: "highlights", on: true)
    run_code('d1 s("bd*32")', sock: editor)
    assert_nothing_sent(editor)
    assert_equal "warning", receive(log)["event"]
    assert ask(editor, op: "highlights", on: false)["ok"]
    run_code('d1 s("bd*32")', sock: editor, gen: 1)
    assert_nothing_sent(editor)
  end

  def test_highlights_requests
    sock = client
    assert_equal({ "id" => 4, "ok" => true }, ask(sock, id: 4, op: "highlights", on: true))
    assert_match(/on must be/, ask(sock, op: "highlights")["error"])
    assert_match(/unknown op/, ask(sock, op: "nope", on: true)["error"])
    refute ask(client(token: nil), op: "highlights", on: true)["ok"]
    assert ask(client(token: nil), op: "highlights", on: true, token: "secret")["ok"]
  end

  def notes(code, count)
    sock = client
    assert ask(sock, op: "notes", on: true)["ok"]
    run_code(code, sock:)
    Array.new(count) { receive(sock) }
  end

  def test_notes
    got = notes('d1 note("[0,4]*16").s("superpiano").color("red").legato(2).nudge(5)', 2)
    assert_equal %w[event slot time dur color s n note orbit], got.first.keys
    assert_equal ["note", "d1", "superpiano", nil, "red"], got.first.values_at("event", "slot", "s", "n", "color")
    assert_equal [0, 4], got.map { it["note"] }.sort
    assert_in_delta Time.now.to_f + 5.2, got.first["time"], 0.3
    assert_in_delta 0.25, got.first["dur"]
  end

  def test_notes_with_only_n_or_a_plain_name
    assert_equal ["bd", 3, nil], notes('d1 s("bd:3*32")', 1).first.values_at("s", "n", "note")
    assert_equal ["hh", nil, nil], notes('d1 "hh*32"', 1).first.values_at("s", "n", "note")
  end

  def test_notes_have_the_orbit
    assert_equal 1, notes('d2 s("bd*32")', 1).first["orbit"]
    @sched.slots.clear
    assert_equal 4, notes('d3 s("bd*32").orbit(4)', 1).first["orbit"]
    @sched.slots.clear
    assert_equal 2, notes('d3 s("bd*32").orbit(2.7)', 1).first["orbit"]
    @sched.slots.clear
    assert_equal 0, notes('d3 s("bd*32").orbit("x")', 1).first["orbit"]
    @sched.slots.clear
    assert_equal 0, notes('d :bass, s("bd*32")', 1).first["orbit"]
  end

  # NaN can't be sent as JSON, and a number alone can't be played.
  def test_notes_that_are_not_numbers_or_not_playable
    assert_nil notes('d1 s("bd*32").fmap { it.merge(n: Float::NAN) }', 1).first["n"]
    sock = client
    ask(sock, op: "notes", on: true)
    run_code('d1 "1*32"', sock:)
    assert_nothing_sent(sock)
  end

  def test_feeds_are_separate
    sock = client
    ask(sock, op: "notes", on: true)
    ask(sock, op: "highlights", on: true)
    assert ask(sock, op: "notes", on: false)["ok"]
    run_code('d1 s("bd*32")', sock:, gen: 1)
    assert_equal %w[highlight highlight], Array.new(2) { receive(sock)["event"] }
  end

  def strips(sock) = receive(sock).then { |msg| [msg["event"], msg["slots"]] }

  def test_mixer_events
    sock = client
    run_code('d1 s("bd"); d :bass, s("bd"); once s("cp")', sock:)
    assert_equal({ "id" => 3, "ok" => true }, ask(sock, id: 3, op: "mix", on: true))
    fresh = { "muted" => false, "solo" => false, "level" => 1, "filter" => 0, "reverb" => 0, "delay" => 0 }
    d1, bass = %w[d1 bass].map { { "slot" => it, **fresh } }
    assert_equal ["mix", [d1, bass]], strips(sock)
    assert_equal({ "ok" => true }, ask(sock, op: "mix", slot: "d1", level: 0.8))
    assert_equal ["mix", [d1 = d1.merge("level" => 0.8), bass]], strips(sock)
    assert ask(client, op: "solo", slots: ["bass"])["ok"]
    assert_equal ["mix", [d1, bass = bass.merge("solo" => true)]], strips(sock)
    run_code("mute :d1", sock:)
    assert_equal ["mix", [d1.merge("muted" => true), bass]], strips(sock)
    assert ask(sock, op: "unmute", slot: "all")["ok"]
    assert_equal ["mix", [d1, bass]], strips(sock)
    @sched.remove(:bass)
    assert_equal ["mix", [d1]], strips(sock)
    @sched.hush
    assert_equal ["mix", []], strips(sock)
  end

  def test_mixer_events_only_for_changes_and_while_asked
    sock = client
    run_code('d1 s("bd")', sock:)
    ask(sock, op: "mix", on: true)
    receive(sock)
    @sched.mix(:d1, level: 1)
    @sched.mix(:d2, level: 0.5)
    @sched.set(:d1, Plink.reify("sn").s)
    assert_nothing_sent(sock)
    ask(sock, op: "mix", on: true)
    assert_equal "mix", receive(sock)["event"], "asking again sends it again"
    assert ask(sock, op: "mix", on: false)["ok"]
    @sched.mute(:d1)
    assert_nothing_sent(sock)
  end

  def test_a_slot_that_stops_by_itself_leaves_the_mixer
    sock = client
    ask(sock, op: "mix", on: true)
    receive(sock)
    @sched.set(:d1, Plink::Pattern.new { |st| st.span.begin.zero? ? [] : raise("boom") })
    assert_equal "d1", receive(sock)["slots"].first["slot"]
    capture_io { @sched.send(:query_slot, :d1, @sched.slots[:d1], 1.0, 2.0) }
    assert_equal([["mix", []], ["stopped", nil]], Array.new(2) { receive(sock).values_at("event", "slots") })
  end

  # A fader in motion, and a client that doesn't read for a while.
  def test_the_last_mixer_state_arrives_at_a_slow_client
    sock = client
    64.times { |i| @sched.set(:"slot#{i}", Plink.silence) }
    ask(sock, op: "mix", on: true)
    4000.times { |i| @sched.mix(:slot0, level: i / 4000.0) }
    @sched.mix(:slot0, level: 1.25)
    count = 0
    count += 1 until receive(sock)["slots"].first["level"] > 1
    assert_operator count, :<, 4000
    assert_nothing_sent(sock)
  end

  def test_level_zero_sends_no_notes
    sock = client
    ask(sock, op: "notes", on: true)
    ask(sock, op: "mix", slot: "d1", level: 0)
    run_code('d1 s("bd*32")', sock:)
    assert_nothing_sent(sock)
    ask(sock, op: "mix", slot: "d1", level: 0.01)
    assert_equal "note", receive(sock)["event"]
  end

  def test_bad_mixer_requests
    sock = client
    run_code('once s("cp")', sock:)
    { { op: "mix" } => /on must be/, { op: "mix", slot: "d1" } => /at least one/, { op: "mix", slot: 1 } => /name/,
      { op: "mix", slot: "d1", level: "1" } => /level must be a number/, { op: "mute", slot: "d9" } => /no slot "d9"/,
      { op: "mute" } => /no slot nil/, { op: "solo", slots: "d1" } => /list/,
      { op: "solo", slots: ["d9"] } => /no slot "d9"/ }.each do |req, error|
      reply = ask(sock, id: 1, **req)
      assert_equal [1, false], reply.values_at("id", "ok")
      assert_match error, reply["error"]
    end
    refute ask(client(token: nil), op: "mix", slot: "d1", level: 0)["ok"]
    assert_equal 1, @sched.mix(:d1)[:level]
  end

  def test_errors_keep_their_lines_with_a_gen
    reply = run_code("d1 s(\"bd\")\nd2 s(\"bd [\")", source: "set.rb", line: 10, gen: 1)
    assert_equal 11, reply["errors"].first["line"]
    assert_match(/  bd \[\n/, reply["error"])
  end

  def test_a_client_that_never_reads_cant_block_events
    client
    Timeout.timeout(5) { 5000.times { Plink.notify(:warning, nil, "x" * 1000) } }
  end

  def test_music_goes_on_when_the_client_leaves
    sock = client
    run_code('d1 s("bd")', sock:)
    sock.close
    sleep 0.1
    assert_predicate @sched, :playing?
    assert_equal ["d1"], @sched.slots.keys.map(&:to_s)
  end

  def test_the_token_is_required
    sock = client(token: nil)
    assert_match(/token/, ask(sock, eval: "d1 1")["error"])
    assert_nil receive(sock)
    assert_empty @sched.slots
    refute ask(client(token: nil), token: "wrong", eval: "d1 1")["ok"]
  end

  def test_bad_requests
    sock = client
    sock.puts "nonsense"
    assert_equal "not valid JSON", receive(sock)["error"]
    assert_match(/line/, ask(sock, eval: "1", line: "x")["error"])
    http = client(token: nil)
    http.puts "GET / HTTP/1.1"
    refute receive(http)["ok"]
    assert_nil receive(http)
  end

  def test_token_file_is_private_and_removed
    assert_equal "secret", File.read(@listener.token_file)
    assert_equal 0o600, File.stat(@listener.token_file).mode & 0o777
    @listener.stop
    refute_path_exists @listener.token_file
  end

  def test_port_in_use
    err = assert_raises(Plink::Listener::Error) { Plink::Listener.new(port: @listener.port, dir: @dir) }
    assert_match(/can't listen on port/, err.message)
    assert_path_exists @listener.token_file
  end
end
