# frozen_string_literal: true

require_relative "test_helper"

class PatchTest < Minitest::Test
  def test_unified_parse_apply_and_revert_round_trip
    before = "one\r\ntwo\r\nlast"
    after = "one\r\nchanged\r\nlast\r\nnew"
    file = Porrima::Patch.parse(Porrima.unified(before, after, old_name: "a/sample", new_name: "b/sample", context: 1)).first
    assert_equal "a/sample", file.old_name
    assert_equal "b/sample", file.new_name
    assert file.applies?(before)
    assert_equal after, file.apply(before)
    assert_equal before, file.revert(after)
    refute file.applies?("stale\n")
  end

  def test_new_and_deleted_files
    created = Porrima::Patch.parse(Porrima.unified("", "new\n", old_name: "/dev/null", new_name: "b/new", context: 0)).first
    assert_equal "new\n", created.apply("")
    deleted = Porrima::Patch.parse(Porrima.unified("old\n", "", old_name: "a/old", new_name: "/dev/null", context: 0)).first
    assert_equal "", deleted.apply("old\n")
  end

  def test_multiple_files_and_omitted_counts
    patch = <<~PATCH
      --- a/one
      +++ b/one
      @@ -1 +1 @@
      -old
      +new
      --- a/two
      +++ b/two
      @@ -0,0 +1 @@
      +created
    PATCH
    files = Porrima::Patch.parse(patch)
    assert_equal 2, files.length
    assert_equal "new\n", files[0].apply("old\n")
    assert_equal "created\n", files[1].apply("")
  end

  def test_malformed_input_raises_patch_error
    ["not a patch\n", "--- old\n", "--- old\n+++ new\n@@ broken\n",
      "diff --cc f\n--- a/f\n+++ b/f\n@@@ -1,1 -1,1 +1,1 @@@\n++x\n", "--- old\n+++ new\n@@ -1 +1 @@\n-old\n"].each do |patch|
      assert_raises(Porrima::PatchError) { Porrima::Patch.parse(patch) }
    end
  end

  def test_parsed_hunks_equal_generated_hunks
    before = "1\n2\n3\n"
    ["1\n2\nnew\n3\n", "1\n3\n", "0\n1\n2\n3\n"].each do |after|
      [0, 1].each do |context|
        parsed = Porrima::Patch.parse(Porrima.unified(before, after, context: context)).first
        assert_equal Porrima.hunks(before, after, context: context), parsed.hunks
      end
    end
  end

  def test_accepts_stripped_blank_context_localized_marker_and_undecodable_heading
    patch = "--- a/f\n+++ b/f\n@@ -1,3 +1,3 @@ r\xE9sum\xE9\n one\n\n-old\n\\ ファイル末尾に改行がありません\n+new\n"
    assert_equal "one\n\nnew\n", Porrima::Patch.parse(patch).first.apply("one\n\nold")
  end

  def test_created_and_deleted_files_must_be_empty_on_the_absent_side
    created = Porrima::Patch.parse("--- /dev/null\n+++ b/f\n@@ -0,0 +1 @@\n+new\n").first
    refute created.applies?("existing\n")
    deleted = Porrima::Patch.parse("--- a/f\n+++ /dev/null\n@@ -1 +0,0 @@\n-old\n").first
    refute deleted.applies?("old\nunseen\n")
    assert_equal %i[added removed], [created.kind, deleted.kind]
  end

  def test_git_extended_headers
    files = Porrima::Patch.parse(<<~'PATCH')
      diff --git a/old name b/new name
      similarity index 100%
      rename from old name
      rename to new name
      diff --git a/my run b/my run
      old mode 100644
      new mode 100755
      diff --git a/empty b/empty
      new file mode 100644
      index 0000000..e69de29
      diff --git a/gone b/gone
      deleted file mode 100755
      index e69de29..0000000
      diff --git a/image.png b/image.png
      index 1111111..2222222 100644
      Binary files a/image.png and b/image.png differ
      diff --git "a/\346\227\245\t\"x\".txt" "b/\346\227\245\t\"x\".txt"
      index 1111111..2222222 100644
      --- "a/\346\227\245\t\"x\".txt"
      +++ "b/\346\227\245\t\"x\".txt"
      @@ -1 +1 @@
      -old
      +new
    PATCH
    assert_equal %i[renamed modified added removed modified modified], files.map(&:kind)
    assert_equal ["a/old name", "b/new name"], [files[0].old_name, files[0].new_name]
    assert_equal ["a/my run", 0o100644, 0o100755], [files[1].old_name, files[1].old_mode, files[1].new_mode]
    assert_equal ["/dev/null", "b/empty", ""], [files[2].old_name, files[2].new_name, files[2].apply("")]
    assert_equal ["a/gone", "/dev/null", 0o100755], [files[3].old_name, files[3].new_name, files[3].old_mode]
    assert files[4].binary
    refute files[4].applies?("")
    assert_equal ["a/日\t\"x\".txt", "new\n"], [files[5].old_name, files[5].apply("old\n")]
  end

  def test_git_header_text_without_extended_headers_is_ignored
    files = Porrima::Patch.parse("diff --git is a command\n--- a/f\n+++ b/f\n@@ -1 +1 @@\n-old\n+new\n")
    assert_equal ["a/f"], files.map(&:old_name)
    assert_raises(Porrima::PatchError) { Porrima::Patch.parse("diff --git a/one b/two\nold mode 100644\nnew mode 100755\n") }
  end

  def test_errors_say_what_is_wrong
    header = "--- a/f\n+++ b/f\n"
    {
      "text\n" => "malformed patch", "--- a/f\n" => "missing new file header", "--- a/f\n@@ -1 +1 @@\n" => "missing new file header",
      "#{header}@@ nothing\n" => "malformed hunk header", "#{header}@@ -1,2 +1,2 @@\n a\n" => "truncated hunk", "#{header}@@ -1 +1 @@\n*a\n" => "truncated hunk",
      "#{header}@@ -1,1 +1,2 @@\n a\n-b\n+c\n" => "hunk line count mismatch", "#{header}@@ -1,2 +1,1 @@\n a\n+b\n-c\n" => "hunk line count mismatch",
      "diff --git a/one b/two\nold mode 100644\n" => "git header lacks file names", "diff --git \"a/x\"\nold mode 100644\n" => "git header lacks file names"
    }.each { |patch, message| assert_equal message, assert_raises(Porrima::PatchError, patch) { Porrima::Patch.parse(patch) }.message }
    assert_empty Porrima::Patch.parse("")
    file = Porrima::Patch.parse("#{header}@@ -1 +1 @@\n-a\n+b\n").first
    assert_equal "hunk no longer applies", assert_raises(Porrima::PatchError) { file.apply("x\n") }.message
    created = Porrima::Patch.parse("--- /dev/null\n+++ b/f\n@@ -0,0 +1 @@\n+a\n").first
    assert_equal "new file already has content", assert_raises(Porrima::PatchError) { created.apply("x") }.message
    assert_equal "deleted file still has content", assert_raises(Porrima::PatchError) { created.revert("a\nb\n") }.message
    assert_equal "", created.revert("a\n")
    binary = Porrima::Patch.parse("diff --git a/f b/f\nindex 1..2 100644\nGIT binary patch\nliteral 1\nx\n").first
    assert_equal [true, "binary patch is not supported"], [binary.binary, assert_raises(Porrima::PatchError) { binary.apply("") }.message]
  end

  def test_names_in_headers
    names = lambda do |old, new|
      Porrima::Patch.parse("--- #{old}\n+++ #{new}\n@@ -1 +1 @@\n-a\n+b\n").first.then { |file| [file.old_name, file.new_name] }
    end
    assert_equal ["a/x y", "b/x"], names.call("a/x y\t2026-01-01 00:00:00", "b/x\t")
    assert_equal ["a/\a\b\t\n\v\f\r\"\\", "b/é8"], names.call('"a/\a\b\t\n\v\f\r\"\\\\"', '"b/\303\2518"')
    assert_equal ["a/x\\t", "b/x\""], names.call('a/x\t', 'b/x"')
    copy = Porrima::Patch.parse("diff --git a/x b/y\nsimilarity index 100%\ncopy from x\ncopy to \"\\303\\251\"\n").first
    assert_equal [:copied, "a/x", "b/é", false, []], [copy.kind, copy.old_name, copy.new_name, copy.binary, copy.hunks]
  end

  def test_text_around_the_files_is_ignored
    patch = "From 1234 Mon Sep 17\nSubject: [PATCH] x\n\n---\n f | 2 +-\n\ndiff --git a/f b/f\nindex 1..2 100644\n--- a/f\n+++ b/f\n@@ -1 +1 @@\n-a\n+b\n-- \n2.40.0\n\n" \
      "diff --git a/g b/g\nold mode 100644\nnew mode 100755\nindex 1..2\n--- a/g\n+++ b/g\n@@ -2 +2 @@\n-c\n+d\n"
    files = Porrima::Patch.parse(patch)
    assert_equal [["a/f", 1, nil], ["a/g", 1, 0o100755]], files.map { |file| [file.old_name, file.hunks.length, file.new_mode] }
    assert_equal ["b\n", "x\nd\n"], [files[0].apply("a\n"), files[1].apply("x\nc\n")]
    assert_equal [2, 2], files[1].hunks[0].edits.map(&:old_line).first(1) + files[1].hunks[0].edits.map(&:new_line).last(1)
  end
end
