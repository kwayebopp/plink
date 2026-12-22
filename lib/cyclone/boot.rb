# frozen_string_literal: true

# This file is part of Cyclone, a Ruby port of the Strudel / TidalCycles pattern language.
# Ported from Strudel <https://codeberg.org/uzu/strudel> (packages/pattern), (C) Strudel contributors,
# and TidalCycles <https://codeberg.org/uzu/tidal>, (C) Tidal contributors.
#
# Cyclone is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

require "socket"
require "tmpdir"
require "fileutils"
require "io/wait"

module Cyclone
  # Starts SuperCollider (sclang, which boots scsynth) with SuperDirt, waits
  # until SuperDirt is listening, and stops both again on #stop.
  #
  # sclang runs in its own process group: Ctrl-C in the REPL doesn't reach
  # it, and #stop can end sclang and the scsynth it started together.
  class Boot
    GUARD = File.expand_path("sclang_guard.sh", __dir__)
    READY = /SuperDirt: listening (?:to Tidal )?on port (\d+)/
    SERVER = /Booting server '[^']*' on address ([\d.]+):(\d+)/
    SCLANG_PATHS = [
      "/Applications/SuperCollider.app/Contents/MacOS/sclang",
      "/Applications/SuperCollider/SuperCollider.app/Contents/MacOS/sclang"
    ].freeze

    class Error < StandardError; end

    attr_reader :pid, :log_path, :port

    def self.sclang_path
      return ENV["SCLANG"] if ENV["SCLANG"] && !ENV["SCLANG"].empty?

      on_path = ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).map { File.join(it, "sclang") }
      (on_path + SCLANG_PATHS).find { File.executable?(it) && !File.directory?(it) }
    end

    # Something (SuperDirt, or an sclang without it) already has the port.
    def self.port_in_use?(port)
      UDPSocket.new.tap { it.bind("0.0.0.0", port) }.close
      false
    rescue Errno::EADDRINUSE
      true
    end

    # True when SuperDirt answers /dirt/hello on +port+.
    def self.superdirt_alive?(port = 57_120, host: "127.0.0.1", timeout: 0.5)
      sock = UDPSocket.new
      sock.bind("127.0.0.1", 0)
      sock.send(OSC.message("/dirt/hello"), 0, host, port)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      loop do
        left = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
        return false if left <= 0 || !sock.wait_readable(left)

        address, = OSC.decode_message(sock.recvfrom(65_536).first)
        return true if address == "/dirt/hello/reply"
      end
    rescue SystemCallError
      false
    ensure
      sock&.close
    end

    # The pids holding UDP +port+, via lsof (empty when unknown).
    def self.port_owners(port)
      out = IO.popen(["lsof", "-nP", "-iUDP:#{port}", "-Fpc"], err: File::NULL, &:read)
      out.scan(/^p(\d+)\nc(.+)$/).map { |pid, cmd| "#{cmd} (pid #{pid})" }
    rescue SystemCallError
      []
    end

    def self.startup_file
      base = if RUBY_PLATFORM.include?("darwin")
               File.expand_path("~/Library/Application Support/SuperCollider")
             else
               File.expand_path("#{ENV.fetch('XDG_CONFIG_HOME', '~/.config')}/SuperCollider")
             end
      File.join(base, "startup.scd")
    end

    # True when the user's startup.scd already starts SuperDirt; then sclang
    # is launched as is, so their audio device and sample settings apply.
    def self.startup_starts_superdirt?(path = startup_file)
      return false unless File.file?(path)

      code = File.read(path, encoding: "UTF-8").scrub.gsub(%r{/\*.*?\*/}m, "").gsub(%r{//[^\n]*}, "")
      code.include?("SuperDirt") && code.match?(/\.start\s*\(/)
    end

    def self.script(port)
      <<~SCD
        (
        s.options.numBuffers = 1024 * 256;
        s.options.memSize = 8192 * 32;
        s.options.numWireBufs = 64;
        s.options.maxNodes = 1024 * 32;
        s.waitForBoot {
          ~dirt = SuperDirt(2, s);
          ~dirt.loadSoundFiles;
          s.sync;
          ~dirt.start(#{port.to_i}, 0 ! 12);
        };
        )
      SCD
    end

    def initialize(port: 57_120, sclang: self.class.sclang_path, log: File.join(Dir.tmpdir, "cyclone-superdirt.log"))
      @port = port
      @sclang = sclang
      @log_path = log
      @pid = nil
    end

    def running? = !@pid.nil?

    # Launches sclang and blocks until SuperDirt is listening. Raises Error
    # (after stopping sclang) on failure or timeout. Yields each output line.
    def start(timeout: 90, &on_line)
      raise Error, "sclang not found: install SuperCollider or set SCLANG" unless @sclang

      args = [@sclang, "-D"]
      unless self.class.startup_starts_superdirt?
        @script = File.join(Dir.tmpdir, "cyclone-superdirt-#{Process.pid}.scd")
        File.write(@script, self.class.script(@port))
        args << @script
      end

      reader, writer = IO.pipe
      # The guard stops SuperCollider when this pipe closes, which the OS
      # does however this process ends (kill -9 too).
      guard_r, @guard_w = IO.pipe
      @pid = Process.spawn("/bin/sh", GUARD, *args, in: guard_r, out: writer, err: writer, pgroup: true)
      writer.close
      guard_r.close
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      wait_ready(reader, timeout, &on_line)
      # SuperDirt says it's listening before scsynth has read all samples
      # (unless startup.scd calls s.sync): playing then gives "no buffer
      # data" and late events. /sync answers once those reads are done.
      left = timeout - (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started)
      wait_server_synced(left) if @server
      self
    rescue StandardError
      stop
      raise
    end

    # Stops sclang and scsynth: SIGTERM to the process group, then SIGKILL.
    def stop(grace: 3)
      return unless @pid

      @guard_w&.close
      @guard_w = nil
      signal_group(:TERM)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + grace
      until exited?
        break if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

        sleep 0.05
      end
      signal_group(:KILL) # scsynth may outlive sclang briefly
      Process.waitpid(@pid) unless exited?
      @pid = nil
      @exited = false
      FileUtils.rm_f(@script) if @script
      @drain&.join(1)
    end

    private

    # Reaps sclang if it has exited (its group may still have members).
    def exited?
      @exited ||= !Process.waitpid(@pid, Process::WNOHANG).nil?
    rescue Errno::ECHILD
      @exited = true
    end

    def signal_group(sig)
      Process.kill(sig, -@pid)
    rescue Errno::ESRCH, Errno::EPERM
      nil
    end

    def wait_server_synced(timeout)
      host, port = @server
      sock = UDPSocket.new
      sock.bind("127.0.0.1", 0)
      id = rand(1 << 30)
      sock.send(OSC.message("/sync", id), 0, host, port)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + [timeout, 1].max
      loop do
        left = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
        raise Error, "SuperDirt's samples didn't finish loading in time (log: #{@log_path})" if left <= 0

        next unless sock.wait_readable([left, 0.5].min)

        address, args = OSC.decode_message(sock.recvfrom(65_536).first)
        return if address == "/synced" && args.first == id
      end
    ensure
      sock&.close
    end

    # Copies sclang's output to the log for as long as it runs, and passes
    # lines to +on_line+ only until SuperDirt is ready.
    def wait_ready(reader, timeout, &on_line)
      @on_line = on_line
      ready = Queue.new
      @drain = Thread.new do
        File.open(@log_path, "w") do |log|
          log.sync = true
          reader.each_line do |line|
            log.write(line)
            @on_line&.call(line)
            @server ||= [::Regexp.last_match(1), ::Regexp.last_match(2).to_i] if line =~ SERVER
            ready << ::Regexp.last_match(1).to_i if line =~ READY
          end
        end
        ready << :exited
      ensure
        reader.close
      end

      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      result = nil
      loop do
        result = ready.pop(timeout: 0.1)
        break if result
        # Children (scsynth) can keep the pipe open after sclang dies.
        break result = :exited if exited?
        break if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      end
      raise Error, "SuperDirt didn't start within #{timeout}s (log: #{@log_path})" if result.nil?
      raise Error, "sclang exited before SuperDirt started (log: #{@log_path})" if result == :exited
      raise Error, "SuperDirt is listening on #{result}, not #{@port}: check your startup.scd" if result != @port
    ensure
      @on_line = nil
    end
  end
end
