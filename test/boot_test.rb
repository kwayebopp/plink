# frozen_string_literal: true

require "test_helper"
require "cyclone/boot"

class BootTest < Minitest::Test
  FAKE = File.expand_path("fixtures/fake_sclang", __dir__)

  def setup
    @pidfile = File.join(Dir.tmpdir, "cyclone-fake-child-#{Process.pid}")
    ENV["FAKE_CHILD_PIDFILE"] = @pidfile
    ENV["FAKE_PORT"] = "57120"
    ENV.delete("FAKE_MODE")
  end

  def teardown
    FileUtils.rm_f(@pidfile)
    %w[FAKE_CHILD_PIDFILE FAKE_PORT FAKE_MODE FAKE_SERVER_PORT].each { ENV.delete(it) }
  end

  def alive?(pid)
    Process.kill(0, pid)
    true
  rescue Errno::ESRCH
    false
  end

  def child_pid = File.read(@pidfile).to_i

  def test_start_waits_for_ready_and_stop_kills_the_whole_group
    boot = Cyclone::Boot.new(sclang: FAKE)
    lines = []
    boot.start(timeout: 5) { lines << it }
    assert boot.running?
    assert(lines.any? { it.include?("SuperDirt: listening") })
    child = child_pid
    assert alive?(child), "fake scsynth should be running"
    boot.stop
    refute boot.running?
    sleep 0.1
    refute alive?(child), "stop must also end sclang's children (scsynth)"
  end

  def test_waits_for_scsynth_to_finish_loading_samples
    server = UDPSocket.new
    server.bind("127.0.0.1", 0)
    ENV["FAKE_SERVER_PORT"] = server.addr[1].to_s
    synced_at = nil
    responder = Thread.new do
      data, (_, port, host) = server.recvfrom(1024)
      address, args = Cyclone::OSC.decode_message(data)
      sleep 0.3 # scsynth still reading buffers
      synced_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      server.send(Cyclone::OSC.message("/synced", *args), 0, host, port) if address == "/sync"
    end
    boot = Cyclone::Boot.new(sclang: FAKE)
    boot.start(timeout: 5)
    returned_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    responder.join
    assert synced_at, "start must send /sync to scsynth"
    assert_operator returned_at, :>=, synced_at
  ensure
    boot&.stop
    server&.close
  end

  def test_scsynth_that_never_syncs_times_out
    server = UDPSocket.new
    server.bind("127.0.0.1", 0)
    ENV["FAKE_SERVER_PORT"] = server.addr[1].to_s
    boot = Cyclone::Boot.new(sclang: FAKE)
    err = assert_raises(Cyclone::Boot::Error) { boot.start(timeout: 1) }
    assert_includes err.message, "samples didn't finish loading"
    refute boot.running?
  ensure
    server&.close
  end

  # SIGKILL skips at_exit, so only the guard can stop SuperCollider then.
  def test_kill_9_of_cyclone_still_stops_supercollider
    ready_file = File.join(Dir.tmpdir, "cyclone-ready-#{Process.pid}")
    lib = File.expand_path("../lib", __dir__)
    code = <<~RUBY
      require "cyclone"
      require "cyclone/boot"
      Cyclone::Boot.new(sclang: #{FAKE.inspect}).start(timeout: 5)
      File.write(#{ready_file.inspect}, "ok")
      sleep
    RUBY
    owner = Process.spawn(RbConfig.ruby, "-I", lib, "-e", code)
    50.times do
      break if File.exist?(ready_file) && File.exist?(@pidfile) && !File.empty?(@pidfile)

      sleep 0.1
    end
    child = child_pid
    assert alive?(child), "fake scsynth should be running"
    Process.kill(:KILL, owner)
    Process.wait(owner)
    40.times do
      break unless alive?(child)

      sleep 0.1
    end
    refute alive?(child), "SuperCollider must stop when cyclone is killed with -9"
  ensure
    FileUtils.rm_f(ready_file)
  end

  def test_early_exit_raises_with_log
    ENV["FAKE_MODE"] = "die"
    boot = Cyclone::Boot.new(sclang: FAKE)
    err = assert_raises(Cyclone::Boot::Error) { boot.start(timeout: 5) }
    assert_includes err.message, "exited before SuperDirt started"
    assert_includes File.read(boot.log_path), "no audio device"
    refute boot.running?
  end

  def test_timeout_raises_and_cleans_up
    ENV["FAKE_MODE"] = "hang"
    boot = Cyclone::Boot.new(sclang: FAKE)
    err = assert_raises(Cyclone::Boot::Error) { boot.start(timeout: 0.5) }
    assert_includes err.message, "didn't start within"
    sleep 0.1
    refute alive?(child_pid)
  end

  def test_wrong_port_is_an_error
    ENV["FAKE_PORT"] = "57130"
    boot = Cyclone::Boot.new(sclang: FAKE)
    err = assert_raises(Cyclone::Boot::Error) { boot.start(timeout: 5) }
    assert_includes err.message, "listening on 57130, not 57120"
  end

  def test_startup_file_detection
    Dir.mktmpdir do |dir|
      f = File.join(dir, "startup.scd")
      File.write(f, "s.waitForBoot { ~dirt = SuperDirt(2, s); ~dirt.start(57120, 0 ! 12) };")
      assert Cyclone::Boot.startup_starts_superdirt?(f)
      File.write(f, "// ~dirt = SuperDirt(2, s); ~dirt.start(57120)\n/* SuperDirt.start() */ s.boot;")
      refute Cyclone::Boot.startup_starts_superdirt?(f)
      refute Cyclone::Boot.startup_starts_superdirt?(File.join(dir, "missing.scd"))
    end
  end

  def test_superdirt_alive_uses_hello_handshake
    server = UDPSocket.new
    server.bind("127.0.0.1", 0)
    port = server.addr[1]
    replier = Thread.new do
      data, (_, from_port, from_host) = server.recvfrom(1024)
      server.send(Cyclone::OSC.message("/dirt/hello/reply"), 0, from_host, from_port) if data.start_with?("/dirt/hello")
    end
    assert Cyclone::Boot.superdirt_alive?(port, timeout: 1)
    replier.join
    assert Cyclone::Boot.port_in_use?(port)
    server.close
    refute Cyclone::Boot.superdirt_alive?(port, timeout: 0.2)
  end

  def test_script_starts_superdirt_on_port
    assert_includes Cyclone::Boot.script(57_130), "~dirt.start(57130"
  end
end
