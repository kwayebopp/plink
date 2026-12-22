# frozen_string_literal: true

require "test_helper"
require "open3"
require "tmpdir"

# Starts the real command, without SuperDirt.
class CLITest < Minitest::Test
  EXE = File.expand_path("../exe/plink", __dir__)

  def plink(*, input:, env: {})
    Dir.mktmpdir do |dir|
      vars = { "XDG_STATE_HOME" => dir, "IRBRC" => File::NULL, "TERM" => "dumb", **env }
      out, status = Open3.capture2e(vars, RbConfig.ruby, EXE, "--no-boot", "--port", "57998", *, stdin_data: input)
      out = out.dup.force_encoding("UTF-8")
      assert_predicate status, :success?, out
      out
    end
  end

  def test_repl_starts_with_options
    assert_match(/=> 42/, plink(input: "6 * 7\n"))
  end

  def test_files_are_utf8_without_a_locale
    Dir.mktmpdir do |dir|
      file = File.join(dir, "set.rb")
      File.write(file, "puts 'é'.size\n")
      assert_match(/^1$/, plink(file, input: "", env: { "LANG" => nil, "LC_ALL" => nil, "LC_CTYPE" => nil }))
    end
  end

  def test_repl_with_listen_and_a_file
    Dir.mktmpdir do |dir|
      file = File.join(dir, "set.rb")
      File.write(file, "d3 s(\"bd\")\n")
      out = plink("--repl", "--listen=0", file, input: "slots\n")
      assert_match(/listening on 127.0.0.1:\d+/, out)
      assert_match(/=> \[:d3\]/, out)
    end
  end
end
