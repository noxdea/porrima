# frozen_string_literal: true

require_relative "test_helper"

class WhitespaceTest < Minitest::Test
  BEFORE = "if ready\nrun(1, 2)\nend\n"
  AFTER = "begin\n  if ready\n    run(1,  2) \r\n  end\n"

  def changes(before, after, mode)
    Porrima.edits(before, after, ignore_whitespace: mode).reject { |edit| edit.kind == :equal }.map(&:text)
  end

  def test_ignores_what_each_mode_names
    assert_equal ["begin\n"], changes(BEFORE, AFTER, :all)
    lines = ["a b", "a b \t", "a b\r", "a  b ", "a\tb", "ab", " a b"]
    {all: lines, amount: lines.first(5), trailing: lines.first(3)}.each do |mode, equal|
      assert_equal equal, lines.select { |line| changes("a b\n", "#{line}\n", mode).empty? }, mode
    end
    assert_empty changes("a", "a\n", :trailing)
    assert_empty changes("\xFF a\n", "\xFFa\n", :all)
    refute_empty changes("\u3000a\n", "a\n", :all)
  end

  def test_diff_views_keep_the_text_of_both_sides
    diff = Porrima.diff(BEFORE, AFTER, ignore_whitespace: :all)
    assert_equal({insertions: 1, deletions: 0, hunks: 1}, diff.stat.to_h)
    assert_equal [{new_line: 1, kind: :added, count: 1}], diff.marks.map(&:to_h)
    assert_equal ["run(1, 2)\n", "    run(1,  2) \r\n"], [diff.rows[2].old_text, diff.rows[2].new_text]
    assert_equal AFTER, diff.hunks.first.new_text
    refute_empty diff
  end

  def test_texts_that_differ_only_in_whitespace_have_no_difference
    diff = Porrima.diff("a\nb\n", "\ta\n b\n", ignore_whitespace: :all)
    assert_empty diff
    assert_empty diff.hunks
    refute_empty Porrima.diff("a\nb\n", "\ta\n b\n")
    refute_empty Porrima.diff("a\nb\n", "\ta\n b\n", ignore_whitespace: :amount)
  end

  def test_rejects_an_unknown_mode
    assert_raises(ArgumentError) { Porrima.edits("a", "b", ignore_whitespace: true) }
  end
end
