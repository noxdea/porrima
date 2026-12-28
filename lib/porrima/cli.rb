# frozen_string_literal: true

require "json"
require "optparse"
require "tempfile"
require "fileutils"

module Porrima
  module CLI
    MAX_BYTES = 10 * 1024 * 1024
    module_function

    def main(argv, input: $stdin, output: $stdout, error: $stderr)
      arguments = argv.dup
      command = %w[diff merge apply].include?(arguments.first) ? arguments.shift : "diff"
      send("run_#{command}", arguments, input, output)
    rescue OptionParser::ParseError, StandardError => exception
      error.puts "porrima: #{exception.message}"
      2
    end

    def run_diff(arguments, input, output)
      options = {context: 3, json: false, quiet: false, max_bytes: MAX_BYTES}
      parser = OptionParser.new do |command|
        command.banner = "Usage: porrima [diff] [options] OLD NEW"
        command.on("-u", "--unified N", Integer) { |value| options[:context] = value }
        command.on("-p", "--show-function") { options[:heading] ||= true }
        command.on("-F", "--show-function-line PATTERN", Regexp) { |value| options[:heading] = value }
        command.on("-w", "--ignore-all-space") { options[:ignore_whitespace] = :all }
        command.on("-b", "--ignore-space-change") { options[:ignore_whitespace] = :amount }
        command.on("--ignore-space-at-eol") { options[:ignore_whitespace] = :trailing }
        command.on("--json") { options[:json] = true }
        command.on("-q", "--quiet") { options[:quiet] = true }
        command.on("--max-bytes N", Integer) { |value| options[:max_bytes] = value }
        command.on("--version") { output.puts VERSION; return 0 }
        command.on("--help") { output.puts command; return 0 }
      end
      parser.parse!(arguments)
      raise OptionParser::MissingArgument, "OLD NEW" unless arguments.length == 2
      budget = Budget.new(max_bytes: options[:max_bytes], on_exceeded: :raise)
      before, after = read_inputs(arguments, input, options[:max_bytes])
      result = Porrima.diff(before, after, context: options[:context], budget: budget, ignore_whitespace: options[:ignore_whitespace])
      unless options[:quiet]
        output.puts JSON.generate(result.to_h) if options[:json]
        output << result.to_unified(old_name: label(arguments[0]), new_name: label(arguments[1]), heading: options[:heading]) unless options[:json] || result.empty?
      end
      result.empty? ? 0 : 1
    end
    private_class_method :run_diff

    def run_merge(arguments, input, output)
      options = {style: :diff3, json: false, quiet: false, max_bytes: MAX_BYTES}
      parser = OptionParser.new do |command|
        command.banner = "Usage: porrima merge [options] BASE OURS THEIRS"
        command.on("--style STYLE", %w[diff3 merge]) { |value| options[:style] = value.to_sym }
        command.on("--json") { options[:json] = true }
        command.on("-q", "--quiet") { options[:quiet] = true }
        command.on("--max-bytes N", Integer) { |value| options[:max_bytes] = value }
        command.on("--version") { output.puts VERSION; return 0 }
        command.on("--help") { output.puts command; return 0 }
      end
      parser.parse!(arguments)
      raise OptionParser::MissingArgument, "BASE OURS THEIRS" unless arguments.length == 3
      texts = read_inputs(arguments, input, options[:max_bytes])
      raise BudgetExceeded, "diff budget exceeded" if texts.sum(&:bytesize) > options[:max_bytes]
      result = Merge.three_way(base: texts[0], ours: texts[1], theirs: texts[2])
      unless options[:quiet]
        output.puts JSON.generate(merge_to_h(result)) if options[:json]
        output << Merge.to_text(result, style: options[:style], labels: arguments.values_at(1, 0, 2).map { |argument| label(argument) }) unless options[:json]
      end
      result.clean? ? 0 : 1
    end
    private_class_method :run_merge

    def run_apply(arguments, input, output)
      options = {reverse: false, check: false, quiet: false, max_bytes: MAX_BYTES}
      parser = OptionParser.new do |command|
        command.banner = "Usage: porrima apply [options] PATCH [FILE]"
        command.on("--reverse") { options[:reverse] = true }
        command.on("--check") { options[:check] = true }
        command.on("-q", "--quiet") { options[:quiet] = true }
        command.on("--max-bytes N", Integer) { |value| options[:max_bytes] = value }
        command.on("--version") { output.puts VERSION; return 0 }
        command.on("--help") { output.puts command; return 0 }
      end
      parser.parse!(arguments)
      raise OptionParser::MissingArgument, "PATCH [FILE]" unless (1..2).cover?(arguments.length)
      patch_text = read(arguments[0], input, options[:max_bytes])
      raise BudgetExceeded, "diff budget exceeded" if patch_text.bytesize > options[:max_bytes]
      files = Patch.parse(patch_text)
      raise PatchError, "FILE is required for a multi-file patch" if arguments[1] && files.length != 1
      moves = files.map { |file| patch_paths(file, options[:reverse], arguments[1]) }
      vacated = files.zip(moves).filter_map { |file, (source, target)| source if source != target && file.kind != :copied }
      originals = Hash.new { |cache, path| cache[path] = File.file?(path) ? read(path) : nil }
      contents = Hash.new { |_, path| originals[path] }
      modes = {}
      files.zip(moves) do |file, (source, target)|
        moved = source && target && source != target
        # Like Git, a rename or copy reads its source as it was before the whole patch.
        original = (moved ? originals : contents)[source] if source
        raise PatchError, "missing file: #{source}" if source && !original && (source != target || file.hunks.empty?)
        occupied = target && source != target && !vacated.include?(target) && !contents[target].to_s.empty?
        raise PatchError, "file already exists: #{target}" if occupied
        content = original.to_s
        raise BudgetExceeded, "diff budget exceeded" if patch_text.bytesize + content.bytesize > options[:max_bytes]
        updated = options[:reverse] ? file.revert(content) : file.apply(content)
        mode = patch_mode(file, options[:reverse]) || (modes[source] unless moved) || (File.stat(source).mode & 0o777 if source && originals[source])
        contents[source] = nil unless source.nil? || file.kind == :copied || (moved && modes.key?(source))
        contents[target], modes[target] = updated, mode || 0o644 if target
      end
      write_updates(contents, modes) unless options[:check]
      moves.map { |source, target| target || source }.uniq.each { |path| output.puts path } unless options[:quiet]
      0
    end
    private_class_method :run_apply

    # Tagged as UTF-8 so that content can join path arguments and JSON output.
    def read(path, input = nil, limit = nil)
      content = path == "-" && input ? input.binmode.read(limit + 1).to_s : File.binread(path)
      content.force_encoding(Encoding::UTF_8)
    end
    private_class_method :read

    def read_inputs(paths, input, limit)
      raise OptionParser::InvalidArgument, "standard input can be read only once" if paths.count("-") > 1
      paths.map { |path| read(path, input, limit) }
    end
    private_class_method :read_inputs

    def label(argument) = argument.dup.force_encoding(Encoding::UTF_8)
    private_class_method :label

    def write_updates(contents, modes)
      contents.each { |path, content| File.unlink(path) if content.nil? && File.file?(path) }
      contents.each { |path, content| atomic_write(path, content, modes.fetch(path)) if content && modes.key?(path) }
    end
    private_class_method :write_updates

    # The path to read and the path to write. An absent side is nil.
    def patch_paths(file, reverse, override)
      source, target = [file.old_name, file.new_name].map { |name| name unless name == "/dev/null" }
      source, target = target, source if reverse
      raise PatchError, "cannot reverse a copy" if reverse && file.kind == :copied
      return [safe_path(source), safe_path(target)] if %i[renamed copied].include?(file.kind) && !override
      path = override || safe_path(source || target)
      [(path if source), (path if target)]
    end
    private_class_method :patch_paths

    def safe_path(name)
      name = name.to_s
      name = name[2..] if name.start_with?("a/", "b/")
      raise PatchError, "unsafe patch path" if name.empty? || name.start_with?("/") || name.split("/").any? { |part| ["", ".", "..", ".git"].include?(part) }
      name
    end
    private_class_method :safe_path

    def patch_mode(file, reverse)
      regular = [file.old_mode, file.new_mode].compact.all? { |mode| mode & 0o170000 == 0o100000 }
      raise PatchError, "only regular files can be patched" unless regular
      mode = reverse ? file.old_mode : file.new_mode
      mode && mode & 0o777
    end
    private_class_method :patch_mode

    def atomic_write(path, content, mode)
      directory = File.dirname(File.expand_path(path))
      FileUtils.mkdir_p(directory)
      Tempfile.create([".porrima-", ".tmp"], directory) do |file|
        file.binmode
        file.chmod(mode)
        file.write(content)
        file.flush
        file.fsync
        file.close
        File.rename(file.path, path)
      end
    end
    private_class_method :atomic_write

    def merge_to_h(result)
      {version: 1, clean: result.clean?, sections: result.sections.map do |section|
        section.is_a?(Merge::Conflict) ? section.to_h.merge(kind: :conflict) : {kind: :text, text: section}
      end}
    end
    private_class_method :merge_to_h
  end
end
