# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "tmpdir"

# Porrima shows changes where Git shows them, and merges as Git merges.
class GitTest < Minitest::Test
  LINES = ["def a\n", "  x\n", "  y\n", "  end\n", "end\n", "\n", "    z\n", "\tq\n", "class B\n", " \n", "      w\n", "  x \n", " x\n", "x\r\n", "x \t\n", "$v\n", "_u\n", "9\n", "\f\n", "\v x\n"].freeze
  ENVIRONMENT = {"GIT_CONFIG_GLOBAL" => File::NULL, "GIT_CONFIG_SYSTEM" => File::NULL, "GIT_CONFIG_NOSYSTEM" => "1", "LC_ALL" => "C"}.freeze

  def git(*arguments)
    output, error, = Open3.capture3(ENVIRONMENT, "git", *arguments, binmode: true)
    assert_empty error.lines.grep(/\A(?:error|fatal)/)
    output
  rescue Errno::ENOENT
    skip "git is not installed"
  end

  def lines(random, count) = Array.new(count) { LINES.sample(random: random) }

  # Git leaves out a count of one.
  def hunks_of(output) = output.lines.drop(2).join.gsub(/^@@ -(\d+)(,\d+)? \+(\d+)(,\d+)? @@/) { "@@ -#{$1}#{$2 || ",1"} +#{$3}#{$4 || ",1"} @@" }

  def assert_like_git(cases, context: 1, options: [], **settings)
    Dir.mktmpdir do |directory|
      cases.each_with_index do |texts, index|
        %w[a b].zip(texts) { |side, text| Dir.mkdir(File.join(directory, side)) unless File.directory?(File.join(directory, side)); File.binwrite(File.join(directory, side, format("%04d", index)), text) }
      end
      Dir.chdir(directory) do
        parts = git("diff", "--no-index", "--no-color", "-U#{context}", *options, "a", "b").force_encoding("UTF-8").split(/^diff --git \S*?(\d{4}) .*\n/).drop(1).each_slice(2).to_h
        cases.each_with_index do |(before, after), index|
          expected = hunks_of(parts.fetch(format("%04d", index), "").sub(/\Aindex .*\n/, ""))
          assert_equal expected, Porrima.unified(before, after, context: context, heading: true, **settings).lines.drop(2).join, [before, after, settings].inspect
        end
      end
    end
  end

  def block_changes(random, count)
    Array.new(count) do
      before = lines(random, random.rand(1..25))
      after = before.dup.insert(random.rand(0..before.length), *lines(random, random.rand(1..6)))
      texts = [before.join, after.join]
      random.rand(2).zero? ? texts : texts.reverse
    end
  end

  def test_an_added_or_removed_block_is_placed_as_in_git
    random = Random.new(5)
    assert_like_git(block_changes(random, 900), context: 0)
    assert_like_git(block_changes(random, 200), context: 3)
    {all: "-w", amount: "-b", trailing: "--ignore-space-at-eol"}.each do |mode, option|
      assert_like_git(block_changes(random, 200).map { |before, after| [before, after.gsub(/ +$/, "")] }, options: [option], ignore_whitespace: mode)
    end
  end

  def test_long_runs_are_placed_as_in_git
    indented = ->(count) { "#{" " * count}x\n" }
    runs = ["\n" * 19, "\n" * 20, "\n" * 21, "\n" * 45, "a\n" * 99, "a\n" * 101, "a\n" * 150, "a\n\n" * 80, "  a\n\n" * 70, indented.call(199), indented.call(200), indented.call(205), "#{"\t" * 24}      x\n", "#{"\t" * 26}x\n", "   \tx\n    \tx\n", "a\n b\n" * 60]
    cases = runs.product(["", "b\n", "  c\n", "\n", indented.call(201)], [1, 2, 3]).map do |run, border, size|
      lines = run.lines
      [border + run + border, border + run + lines.first([size, lines.length].min).join + border]
    end
    assert_like_git(cases)
    assert_like_git(cases.map(&:reverse))
  end

  def test_merges_like_git
    random = Random.new(6)
    changed = lambda do |base|
      size = random.rand(0..3)
      base.dup.tap { |lines| lines[random.rand(0..base.length), size] = Array.new(random.rand(0..3)) { %W[x\n y\n l1\n l5\n].sample(random: random) } }.join
    end
    block = ->(base) { random.rand(2).zero? ? base.dup.insert(random.rand(0..base.length), *lines(random, random.rand(1..4))).join : base.dup.tap { |copy| copy.slice!(random.rand(0..base.length), random.rand(1..4)) }.join }
    Dir.mktmpdir do |directory|
      Dir.chdir(directory) do
        60.times do |index|
          base = Array.new(random.rand(2..12)) { |line| random.rand(3).zero? ? "x\n" : "l#{line}\n" }
          texts = [changed.call(base), base.join, changed.call(base)]
          if index.odd?
            base = Array.new(random.rand(2..16)) { LINES.first(6).sample(random: random) }
            texts = [block.call(base), base.join, block.call(base)]
          end
          texts.map! { |text| text.delete_suffix("\n") } if (index % 8).zero?
          %w[ours base theirs].zip(texts) { |name, text| File.binwrite(name, text) }
          labels = %w[ours base theirs].flat_map { |name| ["-L", name] }
          result = Porrima::Merge.three_way(ours: texts[0], base: texts[1], theirs: texts[2])
          assert_equal git("merge-file", "-p", "--diff3", *labels, "ours", "base", "theirs").force_encoding("UTF-8"), Porrima::Merge.to_text(result), texts.inspect
        end
      end
    end
  end
end
