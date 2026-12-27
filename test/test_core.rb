# frozen_string_literal: true

require_relative "test_helper"

class CoreTest < Minitest::Test
  def changed(before, after)
    Porrima.edits(before, after).reject { |edit| edit.kind == :equal }.map { |edit| (edit.kind == :insert ? "+" : "-") + edit.text }.join
  end

  # The expected places are those of git diff.
  def test_places_a_change_at_the_borders_of_a_block
    one = "class A\n  def one\n    1\n  end\n"
    two = "  def two\n    2\n  end\n"
    three = "\n  def three\n    3\n  end\nend\n"
    assert_equal "#{two}\n".gsub(/^/, "+"), changed(one + three, "#{one}\n#{two}#{three}")
    assert_equal "#{two}\n".gsub(/^/, "-"), changed("#{one}\n#{two}#{three}", one + three)
    assert_equal "\n#{two}".gsub(/^/, "+"), changed("#{one}end\n", "#{one}\n#{two}end\n")
    assert_equal "+  - b\n+    x\n", changed("- a\n    x\n- c\n    x\n", "- a\n    x\n  - b\n    x\n- c\n    x\n")
  end

  def test_places_an_insertion_next_to_the_deletion_it_replaces
    before = "a\nold\nb\nb\n"
    assert_equal "-old\n+b\n", changed(before, "a\nb\nb\nb\n")
  end

  def test_finds_moved_blocks_without_a_quadratic_search
    lines = Array.new(20_000) { |index| "line #{index}\n" }
    started = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
    kinds = Porrima.edits(lines, lines.rotate(5_000)).map(&:kind).tally
    assert_equal({equal: 15_000, insert: 5_000, delete: 5_000}, kinds)
    assert_operator Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - started, :<, 1.5
    mixed = lines.first(3_000).flat_map { |line| [line, "end\n", "\n"] }
    assert_equal 3_000, Porrima.edits(mixed, mixed.rotate(3_000)).count { |edit| edit.kind == :insert }
  end

  def test_apply_and_revert
    hunk = Porrima.hunks("one\ntwo\n", "one\nchanged\n", context: 0).first
    assert_equal "one\nchanged\n", Porrima.apply("one\ntwo\n", hunk)
    assert_equal "one\ntwo\n", Porrima.revert("one\nchanged\n", hunk)
    assert_raises(ArgumentError) { Porrima.apply("stale\n", hunk) }
  end

  def test_budget_replaces_or_raises
    replace = Porrima::Budget.new(max_lines: 1, on_exceeded: :replace)
    assert_equal %i[delete insert], Porrima.edits("old\n", "new\n", budget: replace).map(&:kind)
    strict = Porrima::Budget.new(max_bytes: 1, on_exceeded: :raise)
    assert_raises(Porrima::BudgetExceeded) { Porrima.edits("old", "new", budget: strict) }
  end
end
