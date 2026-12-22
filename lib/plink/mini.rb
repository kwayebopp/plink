# frozen_string_literal: true

# This file is part of Plink, a Ruby port of the Strudel / TidalCycles pattern language.
# Ported from Strudel <https://codeberg.org/uzu/strudel> (packages/pattern), (C) Strudel contributors,
# and TidalCycles <https://codeberg.org/uzu/tidal>, (C) Tidal contributors.
#
# Plink is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

module Plink
  # Mini-notation: Tidal/Strudel's compact string syntax for patterns.
  #
  #   "bd*2 [sn cp]"     sequences and sub-sequences
  #   "<a b c>"          one per cycle
  #   "{a b, c d e}%4"   polymeter
  #   "a b, c"           stack;  "a | b" random choice;  "a . b c" feet
  #   "a*2 a/2 a!3 a@3"  fast, slow, replicate, elongate (also "a _ _")
  #   "a? a?0.3"         random removal
  #   "a(3,8,2)"         euclidean rhythm (pulses, steps, rotation)
  #   "a:3"              lists (e.g. sample number);  "0 .. 7" ranges
  #   "~" or "-"         rest;  "^[a b] c" marks where the step count comes from
  module Mini
    class ParseError < StandardError
      # +raised_from+ is where the string was parsed; the backtrace is left
      # out of what the REPL prints.
      attr_reader :source, :offset, :raised_from

      def initialize(msg, source, offset)
        @raised_from = caller
        @source = source
        @offset = offset
        super("mini: #{msg} at #{offset}\n  #{source}\n  #{' ' * offset}^")
      end
    end

    Atom = Struct.new(:source, :start, :stop)
    Element = Struct.new(:source, :ops, :weight, :reps)
    Seq = Struct.new(:children, :alignment, :seed, :steps_marker, :steps_per_cycle)

    RAND_OFFSET = 0.0003
    STEP_CHAR = /[\p{L}\p{Nl}0-9~\-#.^_']/

    class Parser
      def initialize(src)
        @src = src
        @pos = 0
        @seed = 0
      end

      def parse
        ws
        result = stack_or_choose
        ws
        error("unexpected #{@src[@pos].inspect}") unless eof?
        result
      end

      private

      def eof? = @pos >= @src.length
      def peek(n = 1) = @src[@pos, n]
      # Parse errors carry no backtrace: the caret in the message is what matters
      # when live coding, and the REPL prints just the message.
      def error(msg) = raise(ParseError.new(msg, @src, @pos).tap { it.set_backtrace(["(pattern)"]) })

      def ws
        @pos += 1 while !eof? && @src[@pos].match?(/[ \n\r\t\u00A0]/)
      end

      def accept(str)
        return false unless @src[@pos, str.length] == str

        @pos += str.length
        true
      end

      def expect(str)
        accept(str) or error("expected #{str.inspect}")
      end

      def try_ws(str)
        save = @pos
        ws
        return true if accept(str)

        @pos = save
        false
      end

      def stack_or_choose
        head = sequence
        %w[, | .].each do |sep|
          next unless sep_ahead?(sep)

          list = []
          list << sequence while try_sep(sep)
          alignment = { "," => :stack, "|" => :rand, "." => :feet }[sep]
          seed = alignment == :stack ? nil : next_seed
          return Seq.new([head, *list], alignment, seed, false, nil)
        end
        head
      end

      def sep_ahead?(sep)
        save = @pos
        ok = try_sep(sep)
        @pos = save
        ok
      end

      # A separator is only a "." if it's not part of a step (e.g. "a.b" or ".5").
      def try_sep(sep)
        save = @pos
        ws
        if accept(sep) && (sep != "." || !STEP_CHAR.match?(peek.to_s) || peek.match?(/[ \t]/))
          ws
          return true
        end
        @pos = save
        false
      end

      def polymeter_stack
        list = [sequence]
        list << sequence while try_sep(",")
        Seq.new(list, :polymeter, nil, false, nil)
      end

      def sequence
        ws
        marker = accept("^")
        elements = []
        while (el = slice_with_ops)
          elements << el
        end
        error("expected a step") if elements.empty?
        Seq.new(elements, :fastcat, nil, marker, nil)
      end

      def slice_with_ops
        s = slice
        return nil unless s

        el = Element.new(s, [], 1, 1)
        while (op = slice_op)
          op.call(el)
        end
        el
      end

      def slice
        save = @pos
        ws
        if accept("[")
          ws
          s = stack_or_choose
          ws
          expect("]")
          ws
          return s
        elsif accept("{")
          ws
          s = polymeter_stack
          ws
          expect("}")
          s.steps_per_cycle = slice if accept("%")
          ws
          return s
        elsif accept("<")
          ws
          s = polymeter_stack
          ws
          expect(">")
          ws
          s.alignment = :polymeter_slowcat
          return s
        end
        st = step
        return st if st

        @pos = save
        nil
      end

      def step
        start = @pos
        @pos += 1 while !eof? && STEP_CHAR.match?(@src[@pos])
        text = @src[start...@pos]
        if text.empty? || text == "." || text == "_"
          @pos = start
          return nil
        end
        stop = @pos
        ws
        Atom.new(text, start, stop)
      end

      def number
        m = @src[@pos..].match(/\A-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][-+]?\d+)?/)
        return nil unless m

        @pos += m[0].length
        m[0].match?(/[.eE]/) ? m[0].to_f : m[0].to_i
      end

      def slice_op
        save = @pos
        ws
        if accept("@") || accept("_")
          a = number
          return ->(x) { x.weight += (a || 2) - 1 }
        elsif accept("!")
          a = number
          return lambda do |x|
            x.reps += (a || 2) - 1
            x.ops.reject! { it[0] == :replicate }
            x.ops << [:replicate, x.reps]
            x.weight = x.reps
          end
        end
        @pos = save
        if accept("(")
          ws
          pulse = sequence
          ws
          accept(",")
          ws
          steps = peek == ")" ? nil : sequence
          ws
          accept(",")
          ws
          rot = peek == ")" ? nil : sequence
          ws
          expect(")")
          return ->(x) { x.ops << [:bjorklund, pulse, steps, rot] }
        elsif accept("/")
          a = slice or error("expected a value after /")
          return ->(x) { x.ops << [:slow, a] }
        elsif accept("*")
          a = slice or error("expected a value after *")
          return ->(x) { x.ops << [:fast, a] }
        elsif accept("?")
          a = number
          seed = next_seed
          return ->(x) { x.ops << [:degrade, a, seed] }
        elsif accept(":")
          a = slice or error("expected a value after :")
          return ->(x) { x.ops << [:tail, a] }
        elsif accept("..")
          a = slice or error("expected a value after ..")
          return ->(x) { x.ops << [:range, a] }
        end
        @pos = save
        nil
      end

      def next_seed
        s = @seed
        @seed += 1
        s
      end
    end

    class Compiler
      def initialize(offset = 0, place = nil)
        @offset = offset
        @place = place
      end

      def compile(node)
        case node
        when Atom then atom(node)
        when Element then compile(node.source)
        when Seq then seq(node)
        else raise ArgumentError, "mini: unknown node #{node.class}"
        end
      end

      private

      def atom(node)
        return Plink.silence if ["~", "-"].include?(node.source)

        at = @place&.range(node.start, node.stop)
        Plink.pure(Mini.value(node.source)).with_loc(node.start + @offset, node.stop + @offset, at:)
      end

      def apply_ops(child_node, pat)
        return pat unless child_node.is_a?(Element)

        src = pat.instance_variable_get(:@steps_source)
        child_node.ops.each do |op|
          pat =
            case op[0]
            when :fast then pat.fast(compile(op[1]))
            when :slow then pat.slow(compile(op[1]))
            when :replicate then pat._repeat_cycles(op[1])._fast(op[1])
            when :bjorklund
              _, p, s, r = op
              if s.nil? then pat.seg(compile(p))
              elsif r.nil? then pat.euclid(compile(p), compile(s))
              else pat.euclid_rot(compile(p), compile(s), compile(r))
              end
            when :degrade
              pat._degrade_by_with(Plink.rand._early(RAND_OFFSET * op[2]), op[1] || 0.5)
            when :tail
              friend = compile(op[1])
              pat.fmap { |a| ->(b) { a.is_a?(Array) ? a + [b] : [a, b] } }.app_left(friend)
            when :range
              friend = compile(op[1])
              pat.squeeze_bind { |a| friend.bind { |b| Plink.fastcat(*Mini.range_list(a, b)) } }
            end
        end
        mark(pat, src)
      end

      def mark(pat, flag)
        pat.instance_variable_set(:@steps_source, true) if flag
        pat
      end

      def steps_source?(pat) = pat.instance_variable_get(:@steps_source)
      def weight_of(pat) = pat.instance_variable_get(:@weight) || Rational(1)

      def seq(node)
        children = node.children.map { |c| apply_ops(c, compile(c)) }
        with_steps = children.select { steps_source?(it) }
        lcm_steps = with_steps.empty? ? nil : Time.lcm(*with_steps.map(&:steps))

        pat =
          case node.alignment
          when :stack
            Plink.stack(*children).tap { it.set_steps(lcm_steps) if lcm_steps }
          when :polymeter_slowcat
            Plink.stack(*children.map { it._slow(weight_of(it)) }).tap { it.set_steps(lcm_steps) if lcm_steps }
          when :polymeter
            spc = if node.steps_per_cycle
                    compile(node.steps_per_cycle).fmap { Time.to_r(it) }
                  else
                    Plink.pure(children.empty? ? Rational(1) : weight_of(children.first))
                  end
            Plink.stack(*children.map do |c|
              w = weight_of(c)
              c.fast(spc.fmap { it / w })
            end)
          when :rand
            Plink.choose_in_with(Plink.rand._early(RAND_OFFSET * node.seed)._segment(1), children)
                 .tap { it.set_steps(lcm_steps) if lcm_steps }
          when :feet
            Plink.fastcat(*children)
          else
            weights = node.children.map { |c| Time.to_r(c.is_a?(Element) ? c.weight : 1) }
            total = weights.sum(Rational(0))
            p = Plink.timecat(*weights.zip(children))
            steps = lcm_steps ? total * lcm_steps : total
            p.set_steps(steps)
            p.instance_variable_set(:@weight, total)
            mark(p, node.steps_marker)
          end
        mark(pat, !with_steps.empty?)
      end
    end

    module_function

    def value(src)
      case src
      when /\A-?\d+\z/ then src.to_i
      when /\A-?(\d+\.?\d*|\.\d+)([eE][-+]?\d+)?\z/ then src.to_f
      else src
      end
    end

    def range_list(a, b)
      a = a.to_i
      b = b.to_i
      a <= b ? (a..b).to_a : a.downto(b).to_a
    end

    def parse(src) = Parser.new(src).parse

    # Parses +src+ into a pattern. +offset+ shifts source locations.
    def mini(src, offset: 0) = Compiler.new(offset, Source.place(src)).compile(parse(src))
  end

  self.string_parser = ->(s) { Mini.mini(s) }

  module DSL
    def mini(*strings) = Plink.fastcat(*strings.map { Mini.mini(it) })
    alias m mini
  end
end
