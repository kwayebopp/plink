# frozen_string_literal: true

# This file is part of Plink, a Ruby port of the Strudel / TidalCycles pattern language.
#
# Plink is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

require "json"
require "socket"

module Plink
  # Plays patterns on an Ebb pattern server instead of Plink's own clock.
  # Patterns go over TCP as call trees (Pattern#to_tree); Ebb's clock
  # plays them. See Ebb's docs/protocol.md.
  #
  #   Plink.connect                       # 127.0.0.1:6013
  #   d1 s("bd*2").every(3, fast(2))      # now played by Ebb
  #
  # It answers the scheduler calls the REPL makes, so d1, hush, once,
  # mute, solo and cps work as before.
  class Ebb
    class Error < StandardError; end

    MAX_LINE = 64 * 1024
    Slot = Struct.new(:pattern)

    attr_reader :host, :port, :cps

    def initialize(host = "127.0.0.1", port = 6013, token: nil, timeout: 5, out: $stderr)
      @host = host
      @port = Integer(port)
      @timeout = timeout
      @out = out
      @sock = Socket.tcp(@host, @port, connect_timeout: timeout)
      @lock = Mutex.new
      @write_lock = Mutex.new
      @waiting = {}
      @next_id = 0
      @played = {}
      @solo = []
      @cps = nil
      @reader = Thread.new { read_loop }
      request("hello", token:) if token
    rescue SystemCallError, SocketError, IOError => e
      raise Error, "can't reach Ebb at #{host}:#{port}: #{e.message}"
    end

    def to_s = "Ebb at #{host}:#{port}"

    # Sends one request and waits for its reply; raises Error on an error reply.
    def request(op, **fields)
      queue = Queue.new
      id = @lock.synchronize do
        raise Error, "the connection to #{self} is closed" if @closed

        @waiting[@next_id += 1] = queue
        @next_id
      end
      line = JSON.generate({ id:, op:, **fields })
      raise Error, "#{op}: request is #{line.bytesize} bytes, Ebb takes at most #{MAX_LINE}" if line.bytesize > MAX_LINE

      @write_lock.synchronize { @sock.write("#{line}\n") }
      reply = queue.pop(timeout: @timeout) or raise Error, "#{op}: Ebb didn't answer within #{@timeout} s"
      raise Error, reply["error"] if reply["error"]

      reply
    rescue IOError, SystemCallError => e
      raise Error, "#{op}: lost the connection to #{self} (#{e.message})"
    ensure
      @lock.synchronize { @waiting.delete(id) } if id
    end

    def ping
      reply = request("ping")
      @cps = reply["cps"] if reply["cps"] # older Ebbs don't say
      reply["version"]
    end

    def query(pat, from = 0, to = from + 1) = request("query", pattern: Plink.reify(pat).to_tree, from:, to:)["events"]
    def close = @sock.close

    # -- the scheduler interface the REPL uses --------------------------------

    def set(id, pat)
      pat = Plink.reify(pat)
      request("play", slot: id.to_s, pattern: pat.to_tree)
      @played[id] = Slot.new(pat)
    end

    def once(pat)
      request("once", pattern: Plink.reify(pat).to_tree)
    end

    def remove(id)
      @played.delete(id)
      request("stop", slot: id.to_s)
    end

    def hush
      request("hush")
      true
    end

    # true if Ebb brought something back.
    def unhush
      request("unhush")
      true
    rescue Error => e
      raise unless e.message.include?("nothing to unhush")

      false
    end

    def mute(*ids) = each_slot("mute", ids)
    def unmute(*ids) = each_slot("unmute", ids)

    def solo(*ids)
      @solo |= ids
      send_solo
    end

    def unsolo(*ids)
      ids.empty? ? @solo.clear : @solo -= ids
      send_solo
    end

    def solo_only(*ids)
      @solo = ids
      send_solo
    end

    # Sets a strip in Ebb's mixer. Ebb doesn't tell what it was.
    def mix(id, reset: false, **settings)
      settings = Mixer.check(settings)
      settings = Mixer::DEFAULTS.merge(settings) if reset
      raise Error, "mix: can't read Ebb's mixer from here; give the settings to change" if settings.empty?

      request("mix", slot: id.to_s, **settings)
      settings
    end

    def cps=(value)
      request("setcps", value: value.to_f)
      @cps = value
    end

    # Ebb's slots, with the patterns this client played in them.
    def slots
      reply = request("slots")
      @cps = reply["cps"] if reply["cps"]
      reply["slots"].to_h { |name| [name.to_sym, @played[name.to_sym] || Slot.new(nil)] }
    end

    # Ebb's clock runs on its own.
    def start = true
    def stop = true

    private

    def each_slot(op, ids)
      (ids.empty? ? ["all"] : ids).each { request(op, slot: it.to_s) }
      true
    end

    def send_solo
      request("solo", slots: @solo.map(&:to_s))
      true
    end

    def read_loop
      @sock.each_line do |line|
        handle(JSON.parse(line))
      rescue JSON::ParserError
        @out.puts "plink: ebb sent something that isn't JSON: #{line[0, 80].inspect}"
      end
    rescue IOError, SystemCallError
      nil
    ensure
      waiting = @lock.synchronize do
        @closed = true
        @waiting.values
      end
      waiting.each { it.push({ "error" => "the connection to #{self} closed" }) }
    end

    def handle(msg)
      return report(msg) if msg.key?("event")

      queue = @lock.synchronize { @waiting[msg["id"]] }
      queue&.push(msg)
    end

    # Events Ebb pushes when a slot goes wrong later, printed like Plink's own.
    def report(msg)
      slot = msg["slot"] || "once"
      @out.puts "plink: ebb: #{slot} #{msg['event']}: #{msg['message']}"
      Plink.notify(msg["event"], msg["slot"], msg["message"])
    end
  end

  class << self
    # Plays the REPL's patterns on an Ebb server: "host:port", or host and port.
    def connect(address = "127.0.0.1:6013", port = nil, **)
      host, addr_port = address.to_s.split(":", 2)
      ebb = Ebb.new(host.empty? ? "127.0.0.1" : host, port || addr_port || 6013, **)
      ebb.ping
      require "plink/repl"
      old = REPL.instance_variable_get(:@scheduler)
      old.stop if old && !old.equal?(ebb)
      REPL.scheduler = ebb
    end
  end
end
