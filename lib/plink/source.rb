# frozen_string_literal: true

# This file is part of Plink, a Ruby port of the Strudel / TidalCycles pattern language.
#
# Plink is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

require "prism"

module Plink
  # Tells strings where they are in the code, so an editor can highlight the
  # words of mini-notation as they sound. As in Strudel, the code is changed
  # before it runs: "bd sn" becomes Plink::Source.at("bd sn", ...), which
  # returns the same string with its place attached. Lines stay as they were.
  module Source
    # Where a string's text starts: 0-based line, and column in code points.
    # +text+ is what the string held then, as strings can be changed.
    Place = Struct.new(:source, :gen, :line, :column, :text) do
      # [source, gen, line, from, to] for the characters start...stop of the text.
      def range(start, stop)
        before = text[0, start]
        newline = before.rindex("\n")
        from = newline ? start - newline - 1 : column + start
        [source, gen, line + before.count("\n"), from, from + stop - start]
      end
    end

    @evaluations = []

    class << self
      # The code with its strings marked, or as it was if it can't be done.
      # +line+ is the 0-based line the code starts on, and +locals+ the
      # variables it can see, which decide how some Ruby is parsed.
      def mark(code, source:, gen:, line: 0, locals: [])
        parsed = Prism.parse(code, line: line + 1, scopes: [locals])
        return code unless parsed.success?

        strings = Strings.new.tap { parsed.value.accept(it) }.found
        return code if strings.empty?

        @evaluations << [source, gen].freeze
        marked = insert(code, strings, @evaluations.size - 1)
        Prism.parse(marked, line: line + 1, scopes: [locals]).success? ? marked : code
      end

      # Called by marked code.
      def at(string, evaluation, line, column)
        source, gen = @evaluations.fetch(evaluation)
        placed = string.frozen? ? string.dup : string
        placed.instance_variable_set(:@plink_place, Place.new(source, gen, line, column, string.dup.freeze))
        string.frozen? ? placed.freeze : placed
      end

      # The string's place, or nil if it has none or was changed since.
      def place(string)
        place = string.instance_variable_get(:@plink_place)
        place if place && place.text == string
      end

      private

      # Prism's offsets are in bytes.
      def insert(code, strings, evaluation)
        out = code.b
        strings.sort_by { -it.location.start_offset }.each do |node|
          from = node.location.start_offset
          to = node.location.end_offset
          text = node.content_loc
          out.insert(to, ", #{evaluation}, #{text.start_line - 1}, #{text.start_character_column})")
          # s"bd" is a call: keep the name and Plink apart.
          space = from.positive? && out[from - 1].match?(/[\w?!\x80-\xff]/n) ? " " : ""
          out.insert(from, "#{space}Plink::Source.at(".b)
        end
        out.force_encoding(code.encoding)
      end
    end

    # Finds the string literals that can be marked: "..", '..' and %(..)
    # whose text is just what is written, without escapes or interpolation.
    class Strings < Prism::Visitor
      attr_reader :found

      def initialize
        super
        @found = []
      end

      def visit_string_node(node)
        return unless node.opening&.match?(/\A["'%]/)

        @found << node if node.content_loc.slice == node.unescaped
      end

      # "a" "b" and "a#{b}" are made of string nodes; only code inside #{} counts.
      def visit_interpolated_string_node(node)
        node.parts.grep(Prism::EmbeddedStatementsNode).each { visit(it) }
      end

      # A pattern (`in "a"`) can't hold a call.
      def visit_in_node(node) = visit(node.statements)
      def visit_match_predicate_node(node) = visit(node.value)
      def visit_match_required_node(node) = visit(node.value)
    end
  end
end
