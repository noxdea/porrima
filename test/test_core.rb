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
    started = Process.times.utime
    kinds = Porrima.edits(lines, lines.rotate(5_000)).map(&:kind).tally
    assert_equal({equal: 15_000, insert: 5_000, delete: 5_000}, kinds)
    assert_operator Process.times.utime - started, :<, 1.5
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

  def test_budgets_count_both_sides
    {max_lines: 2, max_bytes: 6}.each do |name, limit|
      assert_equal [false, true], [limit, limit - 1].map { |value| Porrima::Budget.new(name => value).exceeded?(["ab\n"], ["cd\n"]) }
      ["1", -1, 1.0].each { |value| assert_equal "#{name} must be nonnegative", assert_raises(ArgumentError) { Porrima::Budget.new(name => value) }.message }
      assert_equal 0, Porrima::Budget.new(name => 0).public_send(name)
    end
    assert_equal "on_exceeded must be :replace or :raise", assert_raises(ArgumentError) { Porrima::Budget.new(on_exceeded: :stop) }.message
    assert_equal :replace, Porrima::Budget.new.on_exceeded
    budget = Porrima::Budget.new(max_lines: 3)
    diff = Porrima.diff("a\nb\n", "a\nc\n", budget: budget)
    assert_equal %i[delete delete insert insert], diff.edits.map(&:kind)
    assert_equal [[1, 1], [2, 1], [3, 1], [3, 2]], diff.edits.map { |edit| [edit.old_line, edit.new_line] }
    error = assert_raises(Porrima::BudgetExceeded) { Porrima.edits("a\n", "b\n", budget: Porrima::Budget.new(max_lines: 1, on_exceeded: :raise)) }
    assert_equal "diff budget exceeded", error.message
  end

  def test_hunks_apply_at_their_exact_place
    lines = %w[a b a b a].map { |line| "#{line}\n" }
    before = lines.join
    lines.each_index do |index|
      after = lines.dup.tap { |copy| copy[index] = "x\n" }.join
      hunk = Porrima.hunks(before, after, context: 0).first
      assert_equal [after, before], [Porrima.apply(before, hunk), Porrima.revert(after, hunk)]
      assert_raises(ArgumentError) { Porrima.apply(after, hunk) }
    end
    beyond = Porrima::Hunk.new(old_start: 9, old_count: 0, new_start: 10, new_count: 1, edits: [Porrima::Edit.new(kind: :insert, old_line: 10, new_line: 10, text: "x\n")])
    assert_equal "hunk no longer applies", assert_raises(ArgumentError) { Porrima.apply(before, beyond) }.message
  end

  def test_large_texts_with_few_and_many_common_lines_are_rebuilt
    random = Random.new(8)
    [[3_000, 40], [3_000, 100_000], [1_500, 1_200]].each do |size, words|
      before = Array.new(size) { "#{random.rand(words)}\n" }
      after = before.each_slice(50).to_a.shuffle(random: random).flatten(1).map { |line| random.rand(4).zero? ? "#{random.rand(words)}\n" : line }
      edits = Porrima.edits(before, after)
      assert_equal before, edits.reject { |edit| edit.kind == :insert }.map(&:text)
      assert_equal after, edits.reject { |edit| edit.kind == :delete }.map(&:text)
      assert_equal [(1..before.length).to_a, (1..after.length).to_a], [edits.reject { |edit| edit.kind == :insert }.map(&:old_line), edits.reject { |edit| edit.kind == :delete }.map(&:new_line)]
      assert_operator edits.count { |edit| edit.kind == :equal }, :>=, size / 100
    end
  end
end
