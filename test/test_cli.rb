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

  def test_every_command_explains_itself_and_its_errors
    {"diff" => "OLD NEW", "merge" => "BASE OURS THEIRS", "apply" => "PATCH [FILE]"}.each do |command, operands|
      code, output, error = run_cli(command, "--help")
      assert_equal [0, ""], [code, error]
      assert_match(/\AUsage: porrima \[?#{command}\]? \[options\] #{Regexp.escape(operands)}\n/, output)
      assert_equal [0, "#{Porrima::VERSION}\n", ""], run_cli(command, "--version")
      [[], ["1", "2", "3", "4"]].each { |arguments| assert_equal [2, "", "porrima: missing argument: #{operands}\n"], run_cli(command, *arguments) }
      assert_equal [2, "", "porrima: invalid option: --nothing\n"], run_cli(command, "--nothing")
    end
    old, new = path("old", "a\n"), path("new", "b\n")
    assert_equal [2, "", "porrima: context must be nonnegative\n"], run_cli("-u", "-1", old, new)
    assert_equal [2, "", "porrima: invalid argument: standard input can be read only once\n"], run_cli("merge", old, "-", "-")
    assert_equal 2, run_cli("merge", "--style", "other", old, new, new).first
  end

  def test_diff_output_options
    before = Array.new(9) { |line| "#{line}\n" }.join
    old, new = path("old", before), path("new", before.sub("4", "four"))
    assert_equal "--- #{old}\n+++ #{new}\n@@ -2,7 +2,7 @@\n 1\n 2\n 3\n-4\n+four\n 5\n 6\n 7\n", run_cli(old, new)[1]
    assert_equal "--- #{old}\n+++ #{new}\n@@ -4,3 +4,3 @@\n 3\n-4\n+four\n 5\n", run_cli("--unified", "1", old, new)[1]
    assert_equal JSON.parse(JSON.generate(Porrima.diff(before, before.sub("4", "four"), context: 1).to_h)), JSON.parse(run_cli("--json", "-u", "1", old, new)[1])
    assert_equal [0, []], run_cli("--json", old, old).then { |code, output, | [code, JSON.parse(output)["hunks"]] }
  end

  def test_the_limits_count_all_input
    old, new = path("old", "one\n"), path("new", "two\n")
    assert_equal 1, run_cli("--max-bytes", "8", old, new).first
    assert_equal [2, "", "porrima: diff budget exceeded\n"], run_cli("--max-bytes", "7", old, new)
    assert_equal 1, run_cli("merge", "--max-bytes", "12", old, new, path("other", "six\n")).first
    assert_equal [2, "", "porrima: diff budget exceeded\n"], run_cli("merge", "--max-bytes", "11", old, new, path("other"))
    patch = "--- a/old\n+++ b/old\n@@ -1 +1 @@\n-one\n+two\n"
    assert_equal 0, apply_patch(patch, "--check", "--max-bytes", (patch.bytesize + 4).to_s).first
    assert_equal [2, "", "porrima: diff budget exceeded\n"], apply_patch(patch, "--max-bytes", (patch.bytesize + 3).to_s)
    assert_equal [2, "", "porrima: diff budget exceeded\n"], apply_patch(patch, "--max-bytes", (patch.bytesize - 1).to_s)
    assert_equal "one\n", File.binread(old)
  end

  def test_merge_output
    base, ours, theirs = path("base", "a\nb\nc\n"), path("ours", "a\nB\nc\n"), path("theirs", "a\n2\nc\n")
    code, output, = run_cli("merge", "--json", base, ours, theirs)
    conflict = {"base_start" => 2, "base_count" => 1, "base" => "b\n", "ours" => "B\n", "theirs" => "2\n", "kind" => "conflict"}
    text = ->(line) { {"kind" => "text", "text" => line} }
    assert_equal [1, {"version" => 1, "clean" => false, "sections" => [text.call("a\n"), conflict, text.call("c\n")]}], [code, JSON.parse(output)]
    assert_equal "a\n<<<<<<< #{ours}\nB\n||||||| #{base}\nb\n=======\n2\n>>>>>>> #{theirs}\nc\n", run_cli("merge", base, ours, theirs)[1]
    assert_equal [1, "", ""], run_cli("merge", "-q", base, ours, theirs)
    assert_equal [0, "a\nB\nc\n", ""], run_cli("merge", base, ours, "-", input: "a\nb\nc\n")
  end

  RENAME = "diff --git a/%<from>s b/%<to>s\nsimilarity index 100%%\nrename from %<from>s\nrename to %<to>s\n"
  COPY = "diff --git a/%<from>s b/%<to>s\nsimilarity index 100%%\ncopy from %<from>s\ncopy to %<to>s\n"

  def files = Dir.children(@directory).sort.to_h { |name| [name, File.binread(path(name))] }

  def test_renames_and_copies_read_the_files_as_they_were
    path("one", "1\n")
    path("two", "2\n")
    swap = format(RENAME, from: "one", to: "two") + format(RENAME, from: "two", to: "one")
    assert_equal [0, "two\none\n", ""], apply_patch(swap)
    assert_equal({"one" => "2\n", "two" => "1\n"}, files)
    copy = "#{format(COPY, from: "one", to: "three")}--- a/one\n+++ b/three\n@@ -1 +1 @@\n-2\n+3\n"
    edit = "--- a/one\n+++ b/one\n@@ -1 +1 @@\n-2\n+II\n"
    assert_equal [0, "one\nthree\n", ""], apply_patch(edit + copy)
    assert_equal({"one" => "II\n", "two" => "1\n", "three" => "3\n"}, files)
    assert_equal [2, "", "porrima: cannot reverse a copy\n"], apply_patch(copy, "--reverse")
    # An empty file can be replaced, one with text cannot.
    path("empty", "")
    assert_equal [2, "", "porrima: file already exists: two\n"], apply_patch(format(COPY, from: "one", to: "two"))
    assert_equal 0, apply_patch(format(RENAME, from: "one", to: "empty")).first
    assert_equal({"empty" => "II\n", "two" => "1\n", "three" => "3\n"}, files)
    assert_equal [2, "", "porrima: missing file: gone\n"], apply_patch(format(RENAME, from: "gone", to: "new"))
    assert_equal [2, "", "porrima: missing file: gone\n"], apply_patch("diff --git a/gone b/gone\nold mode 100644\nnew mode 100755\n")
  end

  def test_nothing_is_written_when_one_file_of_the_patch_fails
    path("one", "1\n")
    path("two", "2\n")
    change = ->(name, from, to) { "--- a/#{name}\n+++ b/#{name}\n@@ -1 +1 @@\n-#{from}\n+#{to}\n" }
    assert_equal [2, "", "porrima: hunk no longer applies\n"], apply_patch(change.call("one", "1", "I") + change.call("two", "x", "II"))
    assert_equal [2, "", "porrima: hunk no longer applies\n"], apply_patch(change.call("one", "1", "I") + change.call("missing", "x", "II"))
    assert_equal({"one" => "1\n", "two" => "2\n"}, files)
    assert_equal [0, "one\ntwo\n", ""], apply_patch(change.call("one", "1", "I") + change.call("two", "2", "II"), "--check")
    assert_equal({"one" => "1\n", "two" => "2\n"}, files)
  end

  def test_a_named_file_takes_the_place_of_the_names_in_the_patch
    file = path("elsewhere", "old\n")
    patch = "--- a/x\n+++ b/x\n@@ -1 +1 @@\n-old\n+new\n"
    assert_equal [0, "#{file}\n", ""], run_cli("apply", "-", file, input: patch)
    assert_equal "new\n", File.binread(file)
    assert_equal [2, "", "porrima: FILE is required for a multi-file patch\n"], run_cli("apply", "-", file, input: patch * 2)
    assert_equal 0, run_cli("apply", "-q", "-", file, input: "--- a/x\n+++ /dev/null\n@@ -1 +0,0 @@\n-new\n").first
    refute_path_exists file
    assert_equal 0, run_cli("apply", "-q", "-", file, input: "--- /dev/null\n+++ b/x\n@@ -0,0 +1 @@\n+made\n").first
    assert_equal "made\n", File.binread(file)
    assert_equal 0, run_cli("apply", "-q", "-", file, input: format(RENAME, from: "a", to: "b")).first
    assert_equal({"elsewhere" => "made\n"}, files)
  end

  def test_only_paths_and_files_inside_the_directory_are_patched
    ["/etc/x", "a//etc/x", "../x", "a/../x", "a/b/../x", "a/./x", "a/.git/config", "b/x//y", "a/"].each do |name|
      assert_equal [2, "", "porrima: unsafe patch path\n"], apply_patch("--- #{name}\n+++ #{name}\n@@ -0,0 +1 @@\n+x\n"), name
    end
    ["120000", "160000"].each do |mode|
      assert_equal [2, "", "porrima: only regular files can be patched\n"], apply_patch("diff --git a/link b/link\nnew file mode #{mode}\n--- /dev/null\n+++ b/link\n@@ -0,0 +1 @@\n+x\n")
    end
    assert_empty files
    assert_equal 0, apply_patch("--- /dev/null\n+++ .gitignore\n@@ -0,0 +1 @@\n+x\n").first
    assert_equal({".gitignore" => "x\n"}, files)
  end

  def test_the_mode_of_a_file_stays_unless_the_patch_changes_it
    skip("Windows has no such modes") if Gem.win_platform?
    mode = ->(name) { File.stat(path(name)).mode & 0o777 }
    File.chmod(0o640, path("file", "old\n"))
    assert_equal 0, apply_patch("--- a/file\n+++ b/file\n@@ -1 +1 @@\n-old\n+new\n").first
    assert_equal 0o640, mode.call("file")
    assert_equal 0, apply_patch(format(COPY, from: "file", to: "copy")).first
    assert_equal 0, apply_patch("--- /dev/null\n+++ b/made\n@@ -0,0 +1 @@\n+x\n").first
    assert_equal [0o640, 0o644], [mode.call("copy"), mode.call("made")]
    change = "diff --git a/file b/file\nold mode 100644\nnew mode 100755\n"
    assert_equal 0, apply_patch("#{change}--- a/file\n+++ b/file\n@@ -1 +1 @@\n-new\n+newer\n").first
    assert_equal 0o755, mode.call("file")
    assert_equal 0, apply_patch(change, "--reverse").first
    assert_equal 0o644, mode.call("file")
  end
end
