# frozen_string_literal: true

module Porrima
  module Patch
    NULL_NAME = "/dev/null"
    ESCAPES = {"a" => "\a", "b" => "\b", "t" => "\t", "n" => "\n", "v" => "\v", "f" => "\f", "r" => "\r"}.freeze
    private_constant :NULL_NAME, :ESCAPES

    FileDiff = Struct.new(:old_name, :new_name, :hunks, :kind, :old_mode, :new_mode, :binary, keyword_init: true) do
      def applies?(text)
        apply(text)
        true
      rescue PatchError
        false
      end

      def apply(text)
        transform(text, old_name, new_name) { |hunk| [hunk.old_start, hunk.old_count, hunk.old_text, hunk.new_text] }
      end

      def revert(text)
        transform(text, new_name, old_name) { |hunk| [hunk.new_start, hunk.new_count, hunk.new_text, hunk.old_text] }
      end

      private

      def transform(text, source, target)
        raise PatchError, "binary patch is not supported" if binary
        raise PatchError, "new file already has content" if source == NULL_NAME && !text.empty?
        lines = text.lines
        hunks.reverse_each { |hunk| Porrima.send(:replace_lines, lines, *yield(hunk)) }
        result = hunks.empty? ? text : lines.join
        raise PatchError, "deleted file still has content" if target == NULL_NAME && !result.empty?
        result
      rescue ArgumentError => error
        raise PatchError, error.message
      end
    end

    module_function

    def parse(text)
      lines = text.lines
      files = []
      index = 0
      while index < lines.length
        header = {}
        if lines[index].start_with?("diff --git ")
          header, index = parse_git_header(lines, index)
        elsif !lines[index].start_with?("--- ")
          index += 1
          next
        end
        hunks = []
        if lines[index]&.start_with?("--- ")
          header[:old_name] = header_name(lines[index], "--- ")
          index += 1
          raise PatchError, "missing new file header" unless lines[index]&.start_with?("+++ ")
          header[:new_name] = header_name(lines[index], "+++ ")
          index += 1
          while index < lines.length && lines[index].start_with?("@@")
            hunk, index = parse_hunk(lines, index)
            hunks << hunk
          end
        end
        files << file_diff(header, hunks) unless header.empty?
      end
      raise PatchError, "malformed patch" if files.empty? && !text.empty?
      files
    rescue PatchError
      raise
    rescue StandardError => error
      raise PatchError, error.message
    end

    def parse_git_header(lines, index)
      names = lines[index].delete_prefix("diff --git ").chomp
      header = {}
      index += 1
      while index < lines.length
        case lines[index].b.chomp
        when /\Aold mode ([0-7]+)\z/ then header[:old_mode] = $1.to_i(8)
        when /\Anew mode ([0-7]+)\z/ then header[:new_mode] = $1.to_i(8)
        when /\Anew file mode ([0-7]+)\z/ then header.update(kind: :added, new_mode: $1.to_i(8))
        when /\Adeleted file mode ([0-7]+)\z/ then header.update(kind: :removed, old_mode: $1.to_i(8))
        when /\A(rename|copy) (from|to) /
          name = unquote(lines[index].delete_prefix($&).chomp)
          header.update(kind: $1 == "rename" ? :renamed : :copied, ($2 == "from" ? :old_name : :new_name) => name)
        when /\ABinary files .* differ\z/m, "GIT binary patch" then header[:binary] = true
        when /\A(?:index|similarity index|dissimilarity index) / then nil
        else break
        end
        index += 1
      end
      return [header, index] if header.empty?

      if %i[renamed copied].include?(header[:kind])
        header[:old_name] = "a/#{header[:old_name]}"
        header[:new_name] = "b/#{header[:new_name]}"
      elsif !lines[index]&.start_with?("--- ")
        header[:old_name], header[:new_name] = git_names(names)
        header[:old_name] = NULL_NAME if header[:kind] == :added
        header[:new_name] = NULL_NAME if header[:kind] == :removed
      end
      [header, index]
    end
    private_class_method :parse_git_header

    # Unquoted names may contain spaces, so only a repeated path shows where the first one ends.
    def git_names(line)
      names = if line.start_with?('"')
        line.b.scan(/"(?:[^"\\]|\\.)*"/n).map { |name| unquote(name.force_encoding(line.encoding)) }
      else
        middle = line.length / 2
        [line[0, middle], line[(middle + 1)..]]
      end
      same = names.length == 2 && names.map { |name| name.split("/", 2).last }.uniq.length == 1
      raise PatchError, "git header lacks file names" unless same
      names
    end
    private_class_method :git_names

    def file_diff(header, hunks)
      kind = header[:kind] || (header[:old_name] == NULL_NAME ? :added : header[:new_name] == NULL_NAME ? :removed : :modified)
      FileDiff.new(**header, kind: kind, binary: header.fetch(:binary, false), hunks: hunks)
    end
    private_class_method :file_diff

    def header_name(line, prefix)
      name = line.delete_prefix(prefix).chomp
      name.start_with?('"') ? unquote(name) : name.split("\t", 2).first.to_s
    end
    private_class_method :header_name

    # Git quotes names that contain control, quote, or (by default) non-ASCII bytes.
    def unquote(name)
      quoted = name.b[/\A"((?:[^"\\]|\\.)*)"/n, 1]
      return name unless quoted
      quoted.gsub(/\\([0-3][0-7]{2}|.)/n) { $1.length == 3 ? $1.to_i(8).chr.b : ESCAPES.fetch($1, $1).b }.force_encoding(name.encoding)
    end
    private_class_method :unquote

    def parse_hunk(lines, index)
      match = /\A@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@/n.match(lines[index].b)
      raise PatchError, "malformed hunk header" unless match
      old_start, old_count, new_start, new_count = match.captures.map.with_index { |value, offset| value ? value.to_i : [1, 3].include?(offset) ? 1 : nil }
      old_line = old_count.zero? ? old_start + 1 : [old_start, 1].max
      new_line = new_count.zero? ? new_start + 1 : [new_start, 1].max
      old_seen = new_seen = 0
      edits = []
      index += 1
      until old_seen == old_count && new_seen == new_count
        line = lines[index]
        line = " \n" if line == "\n" # GNU diff and mail clients may strip a blank context line.
        raise PatchError, "truncated hunk" unless line && [" ", "-", "+"].include?(line[0])
        kind = {" " => :equal, "-" => :delete, "+" => :insert}.fetch(line[0])
        body = line[1..]
        index += 1
        if lines[index]&.start_with?("\\ ") # The words after the backslash are localized.
          body = body.delete_suffix("\n")
          index += 1
        end
        edits << Edit.new(kind: kind, old_line: old_line, new_line: new_line, text: body)
        unless kind == :insert
          old_line += 1
          old_seen += 1
        end
        unless kind == :delete
          new_line += 1
          new_seen += 1
        end
        raise PatchError, "hunk line count mismatch" if old_seen > old_count || new_seen > new_count
      end
      [Hunk.new(old_start: old_start, old_count: old_count, new_start: new_start, new_count: new_count, edits: edits), index]
    end
    private_class_method :parse_hunk
  end
end
