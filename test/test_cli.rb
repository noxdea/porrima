# frozen_string_literal: true

require_relative "test_helper"
require "json"
require "stringio"
require "tmpdir"
require "fileutils"

class CLITest < Minitest::Test
  def run_cli(*arguments, input: "")
    output, error = StringIO.new, StringIO.new
    code = Porrima::CLI.main(arguments, input: StringIO.new(input.b), output: output, error: error)
    [code, output.string, error.string]
  end

  def setup
    require "porrima/cli"
    @directory = Dir.mktmpdir("porrima-cli-")
  end

  def teardown = FileUtils.remove_entry(@directory)

  def path(name, content = nil)
    location = File.join(@directory, name)
    File.binwrite(location, content) if content
    location
  end

  def test_diff_names_the_function_of_each_hunk
    text = "class A\n  def one\n    1\n    2\n    3\n  end\n\n  def two\n    4\n  end\nend\n"
    old, new = path("old", text), path("new", text.sub("3", "30").sub("4", "40"))
    headers = ->(*options) { run_cli(*options, "-u", "0", old, new)[1].lines(chomp: true).grep(/\A@@/).map { |line| line[/ @@\K.*/] } }
    assert_equal ["", ""], headers.call
    assert_equal [" class A", " class A"], headers.call("-p")
    assert_equal ["   def one", "   def two"], headers.call("-F", "^ *def ")
    assert_equal [" one", " two"], headers.call("-p", "-F", "def (\\w+)")
    assert_equal 2, run_cli("-F", "(", old, new).first
  end

  def test_diff_exit_codes_json_quiet_and_plain_output
    old = path("old", "one\n")
    same = path("same", "one\n")
    changed = path("changed", "two\n")
    assert_equal [0, "", ""], run_cli(old, same)
    code, output, error = run_cli("diff", "--json", old, changed)
    assert_equal 1, code
    assert_equal 1, JSON.parse(output).fetch("version")
    assert_empty error
    assert_equal [1, "", ""], run_cli("--quiet", old, changed)
    code, output, = run_cli(old, changed)
    assert_equal 1, code
    assert_includes output, "@@ -1,1 +1,1 @@"
    refute_includes output, "\e["
  end

  def test_diff_ignores_whitespace_on_request
    old = path("old", "a b\n")
    new = path("new", "a  b\n")
    longer = path("longer", "  a b\nc\n")
    assert_equal 1, run_cli(old, new).first
    assert_equal [0, "", ""], run_cli("-b", old, new)
    assert_equal 1, run_cli("--ignore-space-at-eol", old, new).first
    code, output, = run_cli("-w", old, longer)
    assert_equal 1, code
    assert_equal ["   a b\n", "+c\n"], output.lines.last(2)
  end

  def test_missing_file_and_budget_errors_exit_two
    code, _, error = run_cli(path("missing"), path("also-missing"))
    assert_equal 2, code
    assert_match(/porrima:/, error)
    old = path("old", "one\n")
    new = path("new", "two\n")
    assert_equal 2, run_cli("--max-bytes", "1", old, new).first
  end

  def test_merge_exit_status_and_marker_styles
    base = path("base", "old\n")
    ours = path("ours", "ours\n")
    theirs = path("theirs", "theirs\n")
    code, output, error = run_cli("merge", "--style", "merge", base, ours, theirs)
    assert_equal 1, code
    assert_includes output, "<<<<<<< #{@directory}/ours"
    refute_includes output, "|||||||"
    refute_includes output, "\e["
    assert_empty error
    assert_equal 0, run_cli("merge", base, ours, base).first
  end

  def test_apply_check_write_and_reverse
    file = path("file", "old\n")
    patch = path("change.patch", Porrima.unified("old\n", "new\n", old_name: file, new_name: file, context: 0))
    assert_equal 0, run_cli("apply", "--check", patch, file).first
    assert_equal "old\n", File.binread(file)
    assert_equal 0, run_cli("apply", "--quiet", patch, file).first
    assert_equal "new\n", File.binread(file)
    assert_equal 0, run_cli("apply", "--reverse", "--quiet", patch, file).first
    assert_equal "old\n", File.binread(file)
  end

  def apply_patch(patch, *options)
    Dir.chdir(@directory) { run_cli("apply", *options, "-", input: patch) }
  end

  def test_non_ascii_names_and_content
    old = path("日本語-old", "古い\n")
    new = path("日本語-new", "新しい\n")
    code, output, error = run_cli(old, new)
    assert_equal [1, ""], [code, error]
    assert_includes output, "日本語-old\n"
    assert_includes output, "-古い\n+新しい\n"
    assert_equal "古い\n", JSON.parse(run_cli("--json", old, new)[1]).fetch("edits").first.fetch("text")
    assert_includes run_cli("merge", path("base", ""), old, new)[1], "日本語-new\n"
    assert_equal 1, run_cli("merge", "--json", path("base", ""), old, new).first
  end

  def test_standard_input_replaces_one_operand
    old = path("old", "old\n")
    code, output, = run_cli(old, "-", input: "new\n")
    assert_equal 1, code
    assert_includes output, "+new\n"
    assert_equal 2, run_cli("-", "-").first
    assert_equal 2, run_cli("--max-bytes", "5", old, "-", input: "too long\n").first
  end

  def test_apply_keeps_a_directory_named_like_a_diff_prefix
    Dir.mkdir(path("b"))
    nested = path("b/file", "old\n")
    top = path("file", "old\n")
    assert_equal [0, "b/file\n", ""], apply_patch("--- a/b/file\n+++ b/b/file\n@@ -1 +1 @@\n-old\n+new\n")
    assert_equal ["new\n", "old\n"], [File.binread(nested), File.binread(top)]
  end

  def test_apply_never_discards_content_the_patch_does_not_show
    file = path("file", "old\nunseen\n")
    assert_equal 2, apply_patch("--- a/file\n+++ /dev/null\n@@ -1 +0,0 @@\n-old\n").first
    assert_equal 2, apply_patch("--- /dev/null\n+++ b/file\n@@ -0,0 +1 @@\n+new\n").first
    path("source", "source\n")
    assert_equal 2, apply_patch("diff --git a/source b/file\nsimilarity index 100%\nrename from source\nrename to file\n").first
    assert_equal 2, apply_patch("diff --git a/file b/file\nindex 1..2 100644\nBinary files a/file and b/file differ\n").first
    assert_equal "old\nunseen\n", File.binread(file)
  end

  def test_apply_accumulates_sections_for_one_file
    file = path("file", "a\nb\nc\nd\n")
    patch = "--- a/file\n+++ b/file\n@@ -1 +1 @@\n-a\n+A\n--- a/file\n+++ b/file\n@@ -4 +4 @@\n-d\n+D\n"
    assert_equal [0, "file\n", ""], apply_patch(patch)
    assert_equal "A\nb\nc\nD\n", File.binread(file)
  end

  def test_apply_git_rename_mode_creation_and_deletion_round_trip
    path("old", "one\ntwo\n")
    path("run", "run\n")
    path("gone", "")
    patch = <<~PATCH
      diff --git a/old b/dir/new
      similarity index 50%
      rename from old
      rename to dir/new
      --- a/old
      +++ b/dir/new
      @@ -1,2 +1,2 @@
      -one
      +ONE
       two
      diff --git a/run b/run
      old mode 100644
      new mode 100755
      diff --git a/empty b/empty
      new file mode 100644
      diff --git a/gone b/gone
      deleted file mode 100644
    PATCH
    assert_equal [0, "dir/new\nrun\nempty\ngone\n", ""], apply_patch(patch)
    assert_equal "ONE\ntwo\n", File.binread(path("dir/new"))
    assert_equal [false, true, false], %w[old empty gone].map { |name| File.exist?(path(name)) }
    assert File.executable?(path("run")) unless Gem.win_platform?
    assert_equal 0, apply_patch(patch, "--reverse").first
    assert_equal "one\ntwo\n", File.binread(path("old"))
    assert_equal [false, false, true], %w[dir/new empty gone].map { |name| File.exist?(path(name)) }
    refute File.executable?(path("run")) unless Gem.win_platform?
  end

  def test_help_and_version
    assert_equal [0, "#{Porrima::VERSION}\n", ""], run_cli("--version")
    code, output, = run_cli("merge", "--help")
    assert_equal 0, code
    assert_includes output, "Usage: porrima merge"
  end
end
