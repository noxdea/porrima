# frozen_string_literal: true

module Porrima
  # Reduces lines to what git diff compares under -w (:all), -b (:amount), and --ignore-space-at-eol (:trailing).
  module Whitespace
    MODES = %i[all amount trailing].freeze
    CONTENT = /[^ \t\r\n]/n
    private_constant :CONTENT

    module_function

    def strip(lines, mode)
      raise ArgumentError, "ignore_whitespace must be :all, :amount, or :trailing" unless MODES.include?(mode)

      lines.map do |line|
        line = line.b
        next line.delete(" \t\r\n") if mode == :all

        last = line.rindex(CONTENT)
        line = last ? line.byteslice(0..last) : ""
        mode == :amount ? line.gsub(/[ \t\r\n]+/n, " ") : line
      end
    end
  end
  private_constant :Whitespace
end
