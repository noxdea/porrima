# frozen_string_literal: true

module Porrima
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
    x, y = bisect(left, right) if left.intersect?(right)
    if !x || (x.zero? && y.zero?) || (x == left.length && y == right.length)
      kinds.concat(Array.new(left.length, :delete)).concat(Array.new(right.length, :insert))
    else
      script(left[0...x], right[0...y], kinds)
      script(left[x..], right[y..], kinds)
    end
    kinds.concat(Array.new(suffix, :equal))
  end
  private_class_method :script

  # Diagonals index both arrays from origin, which keeps every index nonnegative.
  def bisect(left, right)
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
      depth += 1
    end
    nil
  end
  private_class_method :bisect
end
