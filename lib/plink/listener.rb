# frozen_string_literal: true

# This file is part of Plink, a Ruby port of the Strudel / TidalCycles pattern language.
#
# Plink is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

require "fileutils"
require "json"
require "openssl"
require "securerandom"
require "socket"
require "stringio"
require "plink/repl"

module Plink
  # Evaluates code sent by an editor (`plink --listen`), as the REPL would.
  # See docs/listen.md for the protocol: one JSON object per line over TCP.
  #
  # It runs any code it is sent, so it listens on loopback only and every
  # connection has to give the token first.
  class Listener
    PORT = 6015
    MAX_LINE = 1024 * 1024
    MAX_VALUE = 2000
    MAX_OUTPUT = 10_000
    EVAL_TIMEOUT = 10
    # Messages waiting for a client that doesn't read. Past this, new ones are dropped.
    MAX_WAITING = 1000
    # Highlights and notes are dropped sooner, to leave room for replies and problems.
    MAX_FEED_WAITING = 500
    # What a client can ask to be sent, and the method that makes the message.
    FEEDS = { "highlights" => :highlight, "notes" => :note }.freeze
    MIXER_OPS = %w[mix mute unmute solo].freeze

    class Error < StandardError; end

    # A connection. Messages go out through a queue and a writer thread, so
    # a client that stops reading can't hold up the scheduler thread, which
    # sends events.
    class Client
      attr_accessor :authed
      attr_reader :feeds

      def initialize(sock)
        @feeds = []
        @mixer_lock = Mutex.new
        @sock = sock
        @queue = Queue.new
        @writer = Thread.new do
          while (msg = @queue.pop)
            msg = mixer_message if msg == :mixer
            next unless msg

            @sock.write("#{JSON.generate(msg)}\n")
          end
        rescue IOError, SystemCallError
          nil
        ensure
          @sock.close
        end
      end

      def send(msg, max: MAX_WAITING)
        @queue << msg if @queue.size < max
      rescue ClosedQueueError
        nil
      end

      # Sends the mixer now and after each #mixer_changed. The block gives its state.
      def watch_mixer(&state)
        @mixer_lock.synchronize do
          @mixer = state
          @mixer_sent = nil
        end
        mixer_changed
      end

      def unwatch_mixer = @mixer_lock.synchronize { @mixer = nil }

      # Only a mark is queued, once, and the state is read when its turn comes:
      # a slow client skips states but always gets the last one.
      def mixer_changed
        @mixer_lock.synchronize do
          return if @mixer.nil? || @mixer_waiting

          @mixer_waiting = true
          @queue << :mixer
        end
      rescue ClosedQueueError
        nil
      end

      # The next line, or nil at the end. Raises Error on one that's too long.
      def read
        line = @sock.gets("\n", MAX_LINE)
        if line && line.bytesize >= MAX_LINE && !line.end_with?("\n")
          raise Error,
                "request longer than #{MAX_LINE} bytes"
        end

        line
      end

      # Sends what is waiting, then closes.
      def finish = @queue.close

      def close
        @queue.close
        @writer.kill
        @sock.close
      end

      private

      def mixer_message
        @mixer_lock.synchronize do
          @mixer_waiting = false
          state = @mixer&.call
          next if state.nil? || state == @mixer_sent

          @mixer_sent = state
          { event: "mix", slots: state }
        end
      end
    end

    attr_reader :port, :token, :token_file

    # Takes the port at once, so a port in use shows before SuperDirt starts;
    # clients are served from #start on.
    def initialize(port: PORT, token: nil, dir: Listener.state_dir, timeout: EVAL_TIMEOUT)
      @token = token.to_s.empty? ? SecureRandom.hex(16) : token
      @timeout = timeout
      @server = TCPServer.new("127.0.0.1", port)
      @port = @server.addr[1]
      @token_file = File.join(dir, "listen-#{@port}.token")
      write_token(dir)
      @clients = []
      @lock = Mutex.new
      @eval_lock = Mutex.new
    rescue SystemCallError => e
      @server&.close
      raise Error, "can't listen on port #{port}: #{e.message}"
    end

    def self.state_dir
      base = ENV["XDG_STATE_HOME"].to_s
      base = File.join(Dir.home, ".local", "state") if base.empty?
      File.join(base, "plink")
    end

    def start
      @handler = Plink.on_event { |event| broadcast(event) }
      @announcer = method(:announce)
      @scheduler = REPL.scheduler
      # Ebb's client has no outputs and no mixer: Ebb sends its own.
      @scheduler.outputs << @announcer if @scheduler.respond_to?(:outputs)
      @watcher = @scheduler.watch { mixer_changed } if @scheduler.respond_to?(:watch)
      @thread = Thread.new do
        loop do
          sock = @server.accept
          Thread.new { serve(sock) }
        end
      rescue IOError, SystemCallError
        nil # closed by #stop
      end
      self
    end

    def stop
      Plink.off_event(@handler)
      @scheduler.outputs.delete(@announcer) if @scheduler.respond_to?(:outputs)
      @scheduler.unwatch(@watcher) if @watcher
      @server.close
      @thread&.join(1)
      @lock.synchronize { @clients.dup }.each(&:close)
      File.delete(@token_file) if File.exist?(@token_file) && File.read(@token_file) == @token
    end

    private

    # Only the user can read the file. It is made anew, so permissions left
    # by an older file don't matter.
    def write_token(dir)
      FileUtils.mkdir_p(dir, mode: 0o700)
      FileUtils.rm_f(@token_file)
      File.open(@token_file, File::WRONLY | File::CREAT | File::EXCL, 0o600) { it.write(@token) }
    end

    def broadcast(event)
      @lock.synchronize { @clients.select(&:authed) }.each { it.send(event) }
    end

    def mixer_changed = @lock.synchronize { @clients.dup }.each(&:mixer_changed)

    # A scheduler output, called ahead of the sound for each event: tells the
    # clients that asked what is about to sound.
    def announce(event)
      clients = @lock.synchronize { @clients.reject { it.feeds.empty? } }
      return if clients.empty?

      FEEDS.each do |op, build|
        listening = clients.select { it.feeds.include?(op) }
        msg = listening.any? && send(build, event)
        listening.each { it.send(msg, max: MAX_FEED_WAITING) } if msg
      end
    end

    # Which words of the source the event comes from.
    def highlight(event)
      ranges = event.hap.context[:locations]&.filter_map { it[:at] }&.uniq
      return if ranges.nil? || ranges.empty?

      { event: "highlight", slot: Plink.slot_name(event.id), ranges:, **timing(event) }
    end

    # What SuperDirt gets to play. n is the pitch for its synths and the
    # sample's number otherwise; only the client can tell which is meant.
    def note(event)
      return unless event.value.is_a?(Hash) || event.value.is_a?(String)

      controls = controls(event)
      { event: "note", slot: Plink.slot_name(event.id), **timing(event),
        s: first(controls[:s])&.to_s&.scrub, n: number(controls[:n]), note: number(controls[:note]),
        orbit: number(SuperDirt.orbit(event))&.floor || 0 }
    end

    # SuperDirt applies nudge and legato itself.
    def timing(event)
      controls = controls(event)
      { time: (event.time + (number(controls[:nudge]) || 0)).to_f,
        dur: (event.delta * (number(controls[:legato]) || 1)).to_f,
        color: controls[:color]&.to_s&.scrub }
    end

    def controls(event) = event.value.is_a?(Hash) ? event.value : { s: event.value }

    # Of a list, SuperDirt gets the first.
    def first(value) = value.is_a?(Array) ? value.first : value

    def number(value)
      value = first(value)
      return unless value.is_a?(Integer) || value.is_a?(Float) || value.is_a?(Rational)

      value = value.to_f if value.is_a?(Rational)
      value if value.finite? # JSON has no NaN or infinity
    end

    def serve(sock)
      client = Client.new(sock)
      @lock.synchronize { @clients << client }
      while (line = client.read)
        reply = answer(client, line)
        client.send(reply) if reply
        break unless client.authed
      end
    rescue Error => e
      client.send(failure({}, e.message))
    rescue IOError, SystemCallError
      nil
    ensure
      @lock.synchronize { @clients.delete(client) }
      client&.finish
    end

    def answer(client, line)
      req = JSON.parse(line)
      return failure({}, "a request must be a JSON object") unless req.is_a?(Hash)

      client.authed ||= OpenSSL.secure_compare(req["token"].to_s, @token)
      return failure(req, "wrong or missing token (it is in #{@token_file})") unless client.authed
      return operate(client, req) if req.key?("op")
      return with_id(req, ok: true, version: VERSION) unless req.key?("eval")

      problem = invalid(req)
      return failure(req, problem) if problem

      source = req["source"] || "editor"
      reply(req, source, **evaluate(req["eval"], source, req["line"] || 0, req["gen"]))
    rescue JSON::ParserError, EncodingError
      failure({}, "not valid JSON")
    end

    def operate(client, req)
      case req["op"]
      when *FEEDS.keys then feed(client, req)
      when "mix" then req.key?("slot") ? mix(req) : follow_mixer(client, req)
      when "mute", "unmute" then mute(req)
      when "solo" then solo(req)
      else failure(req, "unknown op #{req['op'].inspect} (try #{[*FEEDS.keys, *MIXER_OPS].join(', ')})")
      end
    rescue ArgumentError, Ebb::Error => e
      failure(req, e.message)
    end

    def feed(client, req)
      on = switch(req)
      @lock.synchronize { on ? client.feeds.push(req["op"]).uniq! : client.feeds.delete(req["op"]) }
      with_id(req, ok: true)
    end

    def switch(req)
      [true, false].include?(req["on"]) ? req["on"] : raise(ArgumentError, "on must be true or false")
    end

    # The reply goes first, so the first mix event always comes after it.
    def follow_mixer(client, req)
      on = switch(req)
      unless @scheduler.respond_to?(:mixer) && @scheduler.equal?(REPL.scheduler)
        raise ArgumentError, "mix: plink is playing on Ebb, so ask Ebb for its mixer"
      end

      client.unwatch_mixer unless on
      client.send(with_id(req, ok: true))
      client.watch_mixer { @scheduler.mixer } if on
      nil
    end

    def mix(req)
      name = req["slot"]
      raise ArgumentError, "mix: slot must be a slot's name" unless name.is_a?(String) && !name.empty?

      settings = req.slice(*Mixer::RANGES.keys.map(&:to_s)).transform_keys(&:to_sym)
      raise ArgumentError, "mix: give at least one of #{Mixer::RANGES.keys.join(', ')}" if settings.empty?

      REPL.scheduler.mix(name, **settings)
      with_id(req, ok: true)
    end

    def mute(req)
      ids = req["slot"] == "all" ? REPL.scheduler.slots.keys : [playing(req["slot"])]
      REPL.scheduler.public_send(req["op"], *ids)
      with_id(req, ok: true)
    end

    def solo(req)
      raise ArgumentError, "solo: slots must be a list of names" unless req["slots"].is_a?(Array)

      REPL.scheduler.solo_only(*req["slots"].map { playing(it) })
      with_id(req, ok: true)
    end

    # The id of the slot with this name: :bass for d(:bass), "bass" for d("bass").
    def playing(name)
      REPL.scheduler.slots.keys.find { name && Plink.slot_name(it) == name } or
        raise ArgumentError, "no slot #{name.inspect} is playing"
    end

    def invalid(req)
      code, source, first = req.values_at("eval", "source", "line")
      return "eval must be a string" unless code.is_a?(String)
      return "source must be a string" unless source.nil? || source.is_a?(String)

      "line must be a whole number, from 0" unless first.nil? || (first.is_a?(Integer) && first >= 0)
    end

    def with_id(req, **fields) = req["id"].nil? ? fields : { id: req["id"], **fields }

    def failure(req, message) = reply(req, nil, errors: [{ slot: nil, line: nil, message: }])

    # Every field is always there, so clients needn't check. Ebb replies the same way.
    def reply(req, source, errors:, slots: [], value: nil, output: "")
      error = errors.map { "#{"#{source}:#{it[:line] + 1}: " if it[:line]}#{it[:message]}" }.join("\n")
      with_id(req, ok: errors.empty?, slots:, value: (value if errors.empty?), output:, gen: req["gen"],
                   error: (error unless errors.empty?), errors:)
    end

    # One evaluation at a time. It gets its own thread, so code that never
    # returns can be stopped; the music plays on meanwhile.
    def evaluate(code, source, first, gen)
      @eval_lock.synchronize do
        run = REPL::Evaluation.new
        value = nil
        output = capture_stdout do
          worker = Thread.new { value = run_code(run, code, source, first, gen) }
          unless worker.join(@timeout)
            worker.kill
            run.error("still running after #{@timeout} s, so it was stopped")
          end
        end
        result(run, value, output, source)
      end
    end

    def run_code(run, code, source, first, gen)
      Thread.current.report_on_exception = false
      REPL.record(run) do
        # Without a gen, an editor couldn't tell which text a highlight means.
        locals = TOPLEVEL_BINDING.local_variables
        code = Source.mark(code, source:, gen:, line: first, locals:) unless gen.nil?
        show(TOPLEVEL_BINDING.eval(code, source, first + 1))
      rescue SystemExit
        run.error("exit doesn't quit plink from here; stop the plink process instead")
        nil
      rescue Exception => e # rubocop:disable Lint/RescueException
        REPL.report(e)
      end
    end

    # The value as the REPL shows it.
    def show(value) = cut(value.inspect, MAX_VALUE)

    def cut(text, max)
      text = text.scrub
      text.size > max ? "#{text[0, max]}…" : text
    end

    def result(run, value, output, source)
      errors = run.errors.map do |e|
        # A syntax error's message starts with its position, which :line already gives.
        message = e[:error].is_a?(SyntaxError) ? e[:message].sub(/#{Regexp.escape(source)}:\d+: /, "") : e[:message]
        { slot: e[:slot], line: error_line(e, source), message: }
      end
      { slots: run.slots.uniq, value:, output: cut(output, MAX_OUTPUT), errors: }
    end

    # Where in the source an error came from, as a 0-based line, if known:
    # where it was raised, or else the d1 call that reported it.
    def error_line(entry, source)
      err = entry[:error]
      places = [*(err.message if err.is_a?(SyntaxError)), *err&.backtrace,
                *(err.raised_from if err.is_a?(Mini::ParseError)), *entry[:from]]
      at = places.filter_map { it[/\A#{Regexp.escape(source)}:(\d+)/, 1] }.first
      at && (at.to_i - 1)
    end

    # What the code prints (`show`, puts) goes in the reply, and to the terminal too.
    def capture_stdout
      real = $stdout
      $stdout = StringIO.new
      yield
      $stdout.string.tap { real.write(it) }
    ensure
      $stdout = real
    end
  end
end
