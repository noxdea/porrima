# frozen_string_literal: true

module Porrima
  # Edits that a search tries from each end before lines that occur once divide the texts.
  # Its time grows with the square of this number.
  SEARCH_LIMIT = 256
  private_constant :SEARCH_LIMIT

  module_function

  def common_ends(left, right)
    limit = [left.length, right.length].min
    prefix = 0
    prefix += 1 while prefix < limit && left[prefix] == right[prefix]
    limit -= prefix
    suffix = 0
    suffix += 1 while suffix < limit && left[-suffix - 1] == right[-suffix - 1]
    [prefix, suffix]
  end
  private_class_method :common_ends

  # Appends the edit kinds that turn left into right. Items are interned Integers.
  def script(left, right, kinds)
    prefix, suffix = common_ends(left, right)
    left = left.slice(prefix, left.length - prefix - suffix)
    right = right.slice(prefix, right.length - prefix - suffix)
    kinds.concat(Array.new(prefix, :equal))
    x, y = bisect(left, right, SEARCH_LIMIT) if left.intersect?(right)
    if x == :limit
      anchors = anchors(left, right)
      x, y = bisect(left, right) if anchors.empty?
    end
    if anchors&.any?
      from_x = from_y = 0
      anchors.each do |at_x, at_y|
        script(left[from_x...at_x], right[from_y...at_y], kinds)
        kinds << :equal
        from_x, from_y = at_x + 1, at_y + 1
      end
      script(left[from_x..], right[from_y..], kinds)
    elsif !x || (x.zero? && y.zero?) || (x == left.length && y == right.length)
      kinds.concat(Array.new(left.length, :delete)).concat(Array.new(right.length, :insert))
    else
      script(left[0...x], right[0...y], kinds)
      script(left[x..], right[y..], kinds)
    end
    kinds.concat(Array.new(suffix, :equal))
  end
  private_class_method :script

  # The longest run of positions, in order on both sides, of items that occur once on each.
  # It is a longest common subsequence if all items do.
  def anchors(left, right)
    counts, positions = right.tally, right.each_with_index.to_h
    once = left.tally
    tails, previous = [], {}
    left.each_with_index do |item, x|
      next unless once[item] == 1 && counts[item] == 1
      y = positions[item]
      length = tails.bsearch_index { |last| last > y } || tails.length
      previous[y] = [x, length.zero? ? nil : tails[length - 1]]
      tails[length] = y
    end
    result, y = [], tails.last
    while y
      x, before = previous[y]
      result << [x, y]
      y = before
    end
    result.reverse
  end
  private_class_method :anchors

  # Diagonals index both arrays from origin, which keeps every index nonnegative.
  def bisect(left, right, search_limit = nil)
    n, m = left.length, right.length
    limit = (n + m + 1) / 2
    delta = n - m
    odd = delta.odd?
    origin = limit + delta.abs + 1
    forward = Array.new(2 * origin + 1)
    reverse = Array.new(2 * origin + 1)
    forward[origin + 1] = reverse[origin + 1] = 0
    depth = 0
    while depth <= limit
      k = -depth
      while k <= depth
        at = origin + k
        x = k == -depth || (k != depth && forward[at - 1] < forward[at + 1]) ? forward[at + 1] : forward[at - 1] + 1
        y = x - k
        while x < n && y < m && y >= 0 && left[x] == right[y]
          x += 1
          y += 1
        end
        forward[at] = x
        return [x, y] if odd && (opposite = reverse[origin + delta - k]) && x + opposite >= n
        k += 2
      end
      k = -depth
      while k <= depth
        at = origin + k
        x = k == -depth || (k != depth && reverse[at - 1] < reverse[at + 1]) ? reverse[at + 1] : reverse[at - 1] + 1
        y = x - k
        while x < n && y < m && y >= 0 && left[n - x - 1] == right[m - y - 1]
          x += 1
          y += 1
        end
        reverse[at] = x
        if !odd && (opposite = forward[origin + delta - k]) && opposite + x >= n
          return [opposite, opposite - (delta - k)]
        end
        k += 2
      end
      return :limit if depth == search_limit
      depth += 1
    end
    nil
  end
  private_class_method :bisect
end
