# frozen_string_literal: true

require "test_helper"
require "plink/repl"

# Pattern#to_tree: patterns as Ebb call trees.
class TreeTest < Minitest::Test
  include Plink::DSL

  def tree(pat) = Plink.reify(pat).to_tree

  def test_strings_numbers_and_controls
    assert_equal "bd sn", tree("bd sn")
    assert_equal ["s", "bd*2"], tree(s("bd*2"))
    assert_equal ["gain", 0.8, %w[s bd]], tree(s("bd").gain(0.8))
    assert_equal ["s", ["cat", { "list" => %w[bd sn] }]], tree(cat("bd", "sn").s)
    assert_equal ["n", ["fastcat", { "list" => [0, 3] }]], tree(n([0, 3]))
    assert_equal ["fast", { "frac" => [3, 2] }, "a b"], tree("a b".then { fast(3 / 2r, it) })
  end

  def test_function_arguments
    assert_equal ["every", 3, ["fast", 2], %w[s bd]], tree(s("bd").every(3, fast(2)))
    assert_equal ["every", 3, ["rev"], %w[s bd]], tree(s("bd").every(3) { it.rev }) # rubocop:disable Style/SymbolProc
    assert_equal ["every", 3, "rev", %w[s bd]], tree(s("bd").every(3, :rev))
    assert_equal ["when_", 1, "rev", %w[s bd]], tree(s("bd").when(1, :rev))
  end

  def test_operators_constructors_and_signals
    assert_equal ["#", %w[s bd], ["room", 0.3]], tree(s("bd") >> ctrl(room: 0.3))
    assert_equal ["+", ["n", "0 1"], 12], tree(n("0 1") + 12)
    assert_equal ["stack", { "list" => [["s", "bd"], ["s", "hh*4"]] }], tree(s("bd") | s("hh*4"))
    assert_equal ["gain", ["range", 0.5, 1, ["sine"]], %w[s bd]], tree(s("bd").gain(sine.range(0.5, 1)))
    assert_equal ["#", %w[s bd], ["gain", 0.5]], tree(ctrl(s: "bd", gain: 0.5))
  end

  def test_lists_signals_and_operators
    assert_equal ["bjork", { "list" => [3, 8] }, %w[s bd]], tree(s("bd").bjork([3, 8]))
    assert_equal ["wchoose", { "list" => [{ "list" => ["a", 3] }, { "list" => ["b", 1] }] }],
                 tree(wchoose(["a", 3], ["b", 1]))
    assert_equal ["inhabit", { "a" => %w[s bd] }, "a a"], tree(Plink.reify("a a").inhabit(a: s("bd")))
    assert_equal ["gain", ["perlin"], %w[s hh]], tree(s("hh").gain(perlin))
    assert_equal ["mod", 4, ["n", "0 5"]], tree(n("0 5") % 4)
    assert_equal ["pure", { "str" => "up&down" }], tree(pure("up&down"))
  end

  def test_unsendable
    assert_raises(Plink::Tree::Unsendable) { s("bd").fmap { it }.to_tree }
    err = assert_raises(Plink::Tree::Unsendable) { s("bd").every(2) { it.fast(2).rev }.to_tree }
    assert_match(/one call on its pattern/, err.message)
  end

  def test_building_still_plays_the_same
    pat = s("bd*2 sn").every(2, fast(2)).gain(0.8)
    assert_equal 9, pat.first_n_cycles(2).count(&:onset?)
  end
end

# Plink::Ebb against a fake Ebb server on a local port.
class EbbClientTest < Minitest::Test
  include Plink::DSL

  def setup
    @server = TCPServer.new("127.0.0.1", 0)
    @got = Queue.new
    @replies = { "unhush" => { "error" => "nothing to unhush" }, "slots" => { "slots" => ["d1"] },
                 "ping" => { "version" => "0.1.0", "cps" => 0.5625 } }
    @thread = Thread.new do
      @client = @server.accept
      @client.each_line do |line|
        req = JSON.parse(line)
        @got << req
        @client.puts JSON.generate({ "id" => req["id"], "ok" => true }.merge(@replies.fetch(req["op"], {})).compact)
      end
    rescue IOError
      nil
    end
    @log = StringIO.new
    @ebb = Plink::Ebb.new("127.0.0.1", @server.addr[1], out: @log, timeout: 2)
  end

  def teardown
    @ebb.close
    @server.close
    @thread.kill
  end

  def requests = Array.new(@got.size) { @got.pop }

  def test_play_sends_the_tree
    @ebb.set(:d1, s("bd*2").fast(2))
    assert_equal [{ "id" => 1, "op" => "play", "slot" => "d1", "pattern" => ["fast", 2, ["s", "bd*2"]] }], requests
    assert_equal [:d1], @ebb.slots.keys
  end

  def test_commands
    @ebb.hush
    refute @ebb.unhush
    @ebb.mute(:d1)
    @ebb.solo(:d1, :d2)
    @ebb.unsolo
    @ebb.cps = 0.6
    assert_equal([["hush", nil], ["unhush", nil], %w[mute d1], ["solo", %w[d1 d2]], ["solo", []], ["setcps", 0.6]],
                 requests.map { [it["op"], it["slot"] || it["slots"] || it["value"]] })
  end

  def test_mix
    @ebb.mix(:d1, level: 2)
    @ebb.mix(:d1, reset: true, delay: 1)
    @ebb.solo_only(:d3)
    reset = { "level" => 1, "filter" => 0, "reverb" => 0, "delay" => 1 }
    assert_equal([{ "level" => 1.5 }, reset, { "slots" => ["d3"] }], requests.map { it.except("id", "op", "slot") })
    assert_raises(Plink::Ebb::Error) { @ebb.mix(:d1) }
    assert_raises(ArgumentError) { @ebb.mix(:d1, level: "x") }
  end

  def test_tempo_from_ping
    assert_nil @ebb.cps
    @ebb.ping
    assert_in_delta 0.5625, @ebb.cps
  end

  def test_error_reply_raises
    @replies["play"] = { "error" => "tree: unknown function \"fsat\"" }
    err = assert_raises(Plink::Ebb::Error) { @ebb.set(:d1, s("bd")) }
    assert_equal "tree: unknown function \"fsat\"", err.message
  end

  def test_pushed_events_are_printed
    @ebb.ping
    @client.puts JSON.generate({ "event" => "failed", "slot" => "d1",
                                 "message" => "boom; back to its previous pattern" })
    sleep 0.1
    assert_equal "plink: ebb: d1 failed: boom; back to its previous pattern\n", @log.string
  end

  def test_repl_uses_it
    Plink::REPL.scheduler = @ebb
    main = Plink::REPL.install(Object.new, strings: false)
    main.d1 s("bd")
    main.once s("cp")
    assert_equal(%w[play once], requests.map { it["op"] })
  ensure
    Plink::REPL.scheduler = nil
  end
end
