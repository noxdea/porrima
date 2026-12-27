# frozen_string_literal: true

require_relative "porrima/version"
require_relative "porrima/errors"
require_relative "porrima/edit"
require_relative "porrima/budget"
require_relative "porrima/whitespace"
require_relative "porrima/myers"
require_relative "porrima/placement"
require_relative "porrima/hunks"
require_relative "porrima/unified"
require_relative "porrima/diff"
require_relative "porrima/patch"
require_relative "porrima/inline"
require_relative "porrima/merge"
require_relative "porrima/structured"

module Porrima
  module_function

  def diff(before, after, context: 3, budget: nil, ignore_whitespace: nil)
    Diff.new(before, after, context: context, budget: budget, ignore_whitespace: ignore_whitespace)
  end

  # With ignore_whitespace, an equal edit holds the new side's text.
  def edits(before, after, budget: nil, ignore_whitespace: nil)
    old_texts = left = before.is_a?(String) ? before.lines : before
    new_texts = right = after.is_a?(String) ? after.lines : after
    if (budget || Budget::NONE).exceeded?(left, right)
      return numbered(Array.new(left.length, :delete).concat(Array.new(right.length, :insert)), left, right)
    end

    left, right = [left, right].map { |lines| Whitespace.strip(lines, ignore_whitespace) } if ignore_whitespace
    numbered(Placement.adjust(kinds(left, right), left, right, old_texts, new_texts), old_texts, new_texts)
  end

  # The kinds of a shortest list of edits.
  def kinds(left, right)
    prefix, suffix = common_ends(left, right)
    old_lines = left.slice(prefix, left.length - prefix - suffix)
    new_lines = right.slice(prefix, right.length - prefix - suffix)
    kinds = Array.new(prefix, :equal)
    if old_lines.intersect?(new_lines)
      kinds.concat(matched(old_lines, new_lines))
    else
      kinds.concat(Array.new(old_lines.length, :delete), Array.new(new_lines.length, :insert))
    end
    kinds.concat(Array.new(suffix, :equal))
  end
  private_class_method :kinds

  # Leaves the lines without a counterpart out of the search, which they only slow down.
  def matched(old_lines, new_lines)
    ids = {} # Integers compare faster than lines.
    new_lines.each { |line| ids[line] ||= ids.length }
    old_ids = old_lines.map { |line| ids[line] }
    known = {}
    old_ids.each { |id| known[id] = true if id }
    new_ids = new_lines.map { |line| ids[line] }.map { |id| id if known[id] }
    old_at = new_at = 0
    result = []
    script(old_ids.compact, new_ids.compact, []).each do |kind|
      unless kind == :insert
        old_at += 1 and result << :delete until old_ids[old_at]
        old_at += 1
      end
      unless kind == :delete
        new_at += 1 and result << :insert until new_ids[new_at]
        new_at += 1
      end
      result << kind
    end
    result.concat(Array.new(old_ids.length - old_at, :delete), Array.new(new_ids.length - new_at, :insert))
  end
  private_class_method :matched

  def revert(text, hunk)
    replace_hunk(text, hunk.new_start, hunk.new_count, hunk.new_text, hunk.old_text)
  end

  def apply(text, hunk)
    replace_hunk(text, hunk.old_start, hunk.old_count, hunk.old_text, hunk.new_text)
  end

  def identical?(before, after) = before == after

  def numbered(kinds, left, right)
    old_line = new_line = 1
    kinds.map do |kind|
      text = kind == :delete ? left[old_line - 1] : right[new_line - 1]
      edit = Edit.new(kind: kind, old_line: old_line, new_line: new_line, text: text)
      old_line += 1 unless kind == :insert
      new_line += 1 unless kind == :delete
      edit
    end
  end
  private_class_method :numbered

  def replace_hunk(text, *change)
    lines = text.lines
    replace_lines(lines, *change)
    lines.join
  end
  private_class_method :replace_hunk

  def replace_lines(lines, start_line, count, expected, replacement)
    start = count.zero? ? start_line : start_line - 1
    raise ArgumentError, "hunk no longer applies" unless lines.slice(start, count)&.join == expected
    lines[start, count] = replacement.lines
  end
  private_class_method :replace_lines
end
