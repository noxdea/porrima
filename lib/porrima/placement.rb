# frozen_string_literal: true

module Porrima
  # Moves changes that several places fit, such as an added method between two similar ones,
  # to the place where git diff shows them.
  module Placement
    # The equal lines of a text split its changed lines into gaps. sizes holds the number of
    # changed lines before each equal line and at the end.
    Side = Struct.new(:ids, :texts, :sizes)
    MAX_SLIDE = 100
    MAX_BLANKS = 20
    MAX_INDENT = 200
    private_constant :Side, :MAX_SLIDE, :MAX_BLANKS, :MAX_INDENT

    module_function

    # Takes and returns the edit kinds. ids are what the comparison saw of the texts.
    def adjust(kinds, old_ids, new_ids, old_texts, new_texts)
      return kinds unless kinds.include?(:equal) # nothing to move over

      deletions, insertions = [0], [0]
      kinds.each do |kind|
        case kind
        when :delete then deletions[-1] += 1
        when :insert then insertions[-1] += 1
        else
          deletions << 0
          insertions << 0
        end
      end
      old = Side.new(old_ids, old_texts, deletions)
      new = Side.new(new_ids, new_texts, insertions)
      place(old, new.sizes)
      place(new, old.sizes)
      equal, result = 0, []
      old.sizes.each_with_index do |deleted, gap|
        inserted = new.sizes[gap]
        next if deleted.zero? && inserted.zero?
        result.concat(Array.new(gap - equal, :equal), Array.new(deleted, :delete), Array.new(inserted, :insert))
        equal = gap
      end
      result.concat(Array.new(old.sizes.length - 1 - equal, :equal))
    end

    def place(side, others)
      ids, sizes = side.ids, side.sizes
      placed, changed = -1, 0 # the gap of the last placed change, and the changed lines up to it
      sizes.length.times do |gap|
        next if sizes[gap].zero? || gap <= placed
        first = gap + changed
        last = first + sizes[gap]
        begin
          size = last - first
          while first.positive? && ids[first - 1] == ids[last - 1]
            gap, first, last = up(sizes, gap, first, last)
          end
          top = last
          # Next to a change of the other side, both read as one replacement.
          partner = others[gap].positive? ? last : nil
          while last < ids.length && ids[first] == ids[last]
            gap, first, last = down(sizes, gap, first, last)
            partner = last if others[gap].positive?
          end
        end until last - first == size
        target = partner || (top == last ? last : split(side.texts, size, top, last))
        gap, first, last = up(sizes, gap, first, last) while last > target
        placed, changed = gap, last - gap
      end
    end
    private_class_method :place

    # Moves the change over the equal line above it, and joins the change it meets there.
    def up(sizes, gap, first, last)
      size, sizes[gap] = sizes[gap], 0
      first -= 1 + sizes[gap - 1]
      sizes[gap - 1] += size
      [gap - 1, first, last - 1]
    end
    private_class_method :up

    def down(sizes, gap, first, last)
      size, sizes[gap] = sizes[gap], 0
      last += 1 + sizes[gap + 1]
      sizes[gap + 1] += size
      [gap + 1, first + 1, last]
    end
    private_class_method :down

    # The end between top and last whose borders look most like borders of a block.
    def split(texts, size, top, last)
      best = nil
      ([top, last - size - 1, last - MAX_SLIDE].max..last).each do |finish|
        indents, penalties = [finish, finish - size].map { |line| border(texts, line) }.transpose
        candidate = [indents.sum, penalties.sum, finish]
        best = candidate if best.nil? || 60 * (candidate[0] <=> best[0]) + candidate[1] - best[1] <= 0
      end
      best.last
    end
    private_class_method :split

    # The indentation below a border and a penalty for it. The weights are those of Git's
    # indent heuristic, which were fitted to diffs that people had judged.
    def border(texts, line)
      indent = line < texts.length ? indentation(texts[line]) : nil
      blanks_above, above = nearest(texts, line - 1, -1)
      blanks_below, below = nearest(texts, line + 1, 1)
      penalty = 0
      penalty += 1 if above.nil? && blanks_above.zero?
      penalty += 21 if line >= texts.length
      blanks_below = indent ? 0 : blanks_below + 1
      blanks = blanks_above + blanks_below
      penalty += 6 * blanks_below - 30 * blanks
      effective = indent || below
      if effective && above && effective != above
        penalty += if effective > above then blanks.zero? ? -4 : 10
        elsif below && below > effective then blanks.zero? ? 24 : 17
        else blanks.zero? ? 23 : 17
        end
      end
      [effective || -1, penalty]
    end
    private_class_method :border

    # The number of blank lines from a line on, and the indentation of the line after them.
    def nearest(texts, line, step)
      blanks = 0
      while line >= 0 && line < texts.length
        indent = indentation(texts[line])
        return [blanks, indent] if indent
        blanks += 1
        return [blanks, 0] if blanks == MAX_BLANKS
        line += step
      end
      [blanks, nil]
    end
    private_class_method :nearest

    # The columns before the text, nil for a blank line.
    def indentation(text)
      column = 0
      text.each_byte do |byte|
        case byte
        when 32 then column += 1
        when 9 then column += 8 - column % 8
        when 10, 13 then nil
        else return column
        end
        return MAX_INDENT if column >= MAX_INDENT
      end
      nil
    end
    private_class_method :indentation
  end
  private_constant :Placement
end
