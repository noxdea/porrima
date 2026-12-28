# frozen_string_literal: true

module Porrima
  # What Git takes for the start of a function in files without a pattern of their own.
  HEADING = /\A[A-Za-z_$]/n
  HEADING_BYTES = 80
  private_constant :HEADING, :HEADING_BYTES

  # heading names the function around each hunk after its line numbers. It is true for the rule of Git, or a pattern
  # for the lines that count, whose first group is the text to show.
  def unified(before, after, old_name: "a/file", new_name: "b/file", context: 3, budget: nil,
    ignore_whitespace: nil, heading: nil)
    output = +"--- #{old_name}\n+++ #{new_name}\n"
    headings = Porrima.send(:headings, before, heading) if heading
    hunks(before, after, context: context, budget: budget, ignore_whitespace: ignore_whitespace).each do |hunk|
      output << "@@ -#{hunk.old_start},#{hunk.old_count} +#{hunk.new_start},#{hunk.new_count} @@"
      output << headings.call(hunk.old_count.zero? ? hunk.old_start : hunk.old_start - 1) if headings
      output << "\n"
      hunk.edits.each do |edit|
        output << {equal: " ", delete: "-", insert: "+"}.fetch(edit.kind) << edit.text
        output << "\n\\ No newline at end of file\n" unless edit.text.end_with?("\n")
      end
    end
    output
  end
  module_function :unified

  # Answers with the last heading in the given number of lines, which must not decrease.
  def self.headings(before, pattern)
    lines, position, found = before.is_a?(String) ? before.lines : before, 0, ""
    pattern = HEADING if pattern == true
    lambda do |count|
      row = (count - 1).downto(position).find { |index| pattern.match?(heading_text(lines[index], pattern)) }
      position = count
      return found unless row

      text = heading_text(lines[row], pattern)
      text = pattern.match(text).captures.first || text
      text = text.byteslice(0, HEADING_BYTES).force_encoding(lines[row].encoding).scrub("").rstrip
      found = text.empty? ? "" : " #{text}"
    end
  end

  # Lines may hold bytes that are not valid in their encoding.
  def self.heading_text(line, pattern) = pattern.equal?(HEADING) ? line.b : line.scrub
  private_class_method :headings, :heading_text
end
