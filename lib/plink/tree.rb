# frozen_string_literal: true

# This file is part of Plink, a Ruby port of the Strudel / TidalCycles pattern language.
#
# Plink is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

module Plink
  # Patterns remember how they were built, so they can be sent to an Ebb
  # pattern server as a tree of function calls (see Ebb's docs/protocol.md):
  #
  #   s("bd*2").every(3, fast(2)).to_tree
  #   # => ["every", 3, ["fast", 2], ["s", "bd*2"]]
  #
  # Each user-facing call (registered functions, controls, composers,
  # operators, strings turned into patterns) records itself on the pattern
  # it returns. A pattern built some other way (fmap, a Plink internal, a
  # block that does more than one call) can't be sent and raises
  # Tree::Unsendable.
  module Tree
    class Unsendable < StandardError; end

    # Plink names that Ebb spells differently.
    NAMES = { when: "when_" }.freeze

    # A list sent as-is ({"list": [...]}), such as stack's patterns.
    List = Data.define(:items)
    # A string sent as-is ({"str": ...}) rather than as mini-notation.
    Str = Data.define(:value)

    # Stands for the pattern a block is applied to while it is probed.
    HOLE = Object.new.freeze

    module_function

    # Returns +obj+ (a copy, for patterns) carrying +recipe+.
    def mark(obj, recipe)
      return obj unless obj.is_a?(Pattern) || obj.is_a?(Proc)

      obj = obj.dup if obj.is_a?(Pattern)
      obj.instance_variable_set(:@tree_recipe, recipe)
      obj
    end

    def recipe(obj) = obj.instance_variable_get(:@tree_recipe)

    def name(n) = NAMES.fetch(n.to_sym, n.to_s)

    # The tree for a pattern, or for an argument of a call.
    def of(x)
      case x
      when Pattern then pattern(x)
      when String, Integer, true, false, nil then x
      when Float then x.finite? ? x : unsendable("#{x} isn't a number Ebb can take")
      when Rational then x.denominator == 1 ? x.to_i : { "frac" => [x.numerator, x.denominator] }
      when Symbol then x.to_s
      when Str then { "str" => x.value }
      when List then { "list" => x.items.map { of(it) } }
      when Array, Range then array(x.to_a)
      when Hash then control_map(x)
      when Proc, Method then function(x)
      else unsendable("can't send #{x.class} to Ebb")
      end
    end

    def pattern(pat)
      r = recipe(pat)
      unsendable(<<~MSG.tr("\n", " ").strip) unless r
        this pattern was built with something Ebb can't be sent (a Plink-only internal,
        fmap, or a block doing more than one call)
      MSG
      build(r)
    end

    def build(r)
      case r.first
      when :hole then HOLE
      when :tree then r[1]
      when :call then [name(r[1]), *call_args(r[1], r[2]), of(r[3])]
      when :ctor then [name(r[1]), *r[2].map { of(it) }]
      when :infix then [r[1], of(r[2]), of(r[3])]
      when :ctrl then ctrl_tree(r[1])
      end
    end

    # Arguments that Ebb takes as plain lists or objects rather than patterns.
    def call_args(fname, args)
      case fname
      when :bjork then [of(nested(Array(args.first)))]
      when :inhabit then [args.first.to_h { |k, v| [k.to_s, of(v)] }]
      else args.map { of(it) }
      end
    end

    # A function argument: a name, a call without its pattern, or a block
    # that makes exactly one call on its pattern.
    def function(f)
      r = recipe(f)
      return [name(r[1]), *r[2].map { of(it) }] if r&.first == :partial

      probe = mark(Pattern.new { unsendable("a block's pattern can't be played while it is sent to Ebb") }, [:hole])
      result = Plink.to_fn(f).call(probe)
      r = result.is_a?(Pattern) && recipe(result)
      if r&.first == :call && r[3].is_a?(Pattern) && recipe(r[3])&.first == :hole
        return [name(r[1]), *r[2].map { of(it) }]
      end

      unsendable("a block sent to Ebb must make one call on its pattern, like { it.fast(2) } or fast(2)")
    rescue ArgumentError => e
      unsendable("can't send this block to Ebb: #{e.message}")
    end

    # A Ruby array is a sequence, as in reify; an array of functions is
    # a list of them (layer).
    def array(items)
      return { "list" => items.map { of(it) } } if items.any? && items.all? { Plink.callable?(it) && !it.is_a?(Symbol) }

      ["fastcat", { "list" => items.map { of(it) } }]
    end

    # wchoose pairs and the like: inner arrays stay lists.
    def nested(x) = x.is_a?(Array) ? List.new(x.map { nested(it) }) : x

    def control_map(hash)
      hash.to_h do |k, v|
        unless v.is_a?(String) || v.is_a?(Numeric) || v == true || v == false
          unsendable("control values sent to Ebb must be numbers or strings, got #{v.inspect}")
        end
        [Controls.all.fetch(k.to_sym, k).to_s, v.is_a?(Rational) ? v.to_f : v]
      end
    end

    # ctrl(s: "bd", gain: 0.8): structure from the first control, the rest set onto it.
    def ctrl_tree(kw)
      names = Controls.all
      trees = kw.map { |k, v| [names.fetch(k.to_sym, k).to_s, of(v)] }
      trees.drop(1).reduce(trees.first) { |acc, t| ["#", acc, t] }
    end

    def unsendable(msg) = raise(Unsendable, msg)
  end

  class Pattern
    # The pattern as an Ebb call tree (JSON-ready arrays, hashes and scalars).
    def to_tree = Tree.of(self)
  end

  # -- recording ------------------------------------------------------------

  module TreeRecording
    # Ebb's names for Plink's constructors.
    CTORS = { stack: :stack, slowcat: :cat, fastcat: :fastcat, choose_cycles: :choose_cycles }.freeze
    SIGNALS = %i[sine cosine saw isaw tri square rand sine2 cosine2 saw2 isaw2 tri2 square2 rand2
                 isquare itri perlin brand].freeze

    # Plink-level constructors: strings, numbers, lists, signals, ctrl.
    module PlinkMethods
      def reify(thing)
        pat = super
        case thing
        when String, Numeric, true, false then Tree.mark(pat, [:tree, Tree.of(thing)])
        when Hash then Tree.mark(pat, [:tree, Tree.control_map(thing)])
        when Array, Range then Tree.mark(pat, [:tree, Tree.array(thing.to_a)])
        else pat
        end
      end

      CTORS.each do |meth, ebb|
        define_method(meth) { |*pats| Tree.mark(super(*pats), [:ctor, ebb, [Tree::List.new(pats)]]) }
      end
      SIGNALS.each { |sig| define_method(sig) { Tree.mark(super(), [:ctor, sig, []]) } }
      %i[irand run randrun brand_by].each { |sig| define_method(sig) { |n| Tree.mark(super(n), [:ctor, sig, [n]]) } }
      %i[choose wchoose wchoose_cycles].each do |meth|
        define_method(meth) { |*xs| Tree.mark(super(*xs), [:ctor, meth, [Tree::List.new(xs.map { Tree.nested(it) })]]) }
      end

      # A string given to pure is a plain value, not mini-notation.
      def pure(value) = Tree.mark(super, [:ctor, :pure, [value.is_a?(String) ? Tree::Str.new(value) : value]])
      def silence = Tree.mark(super, [:tree, nil])
      def ctrl(hash = nil, **kw) = Tree.mark(super, [:ctrl, (hash || {}).merge(kw)])
    end

    # s("bd"), n("0 1") ...: a control built from one value.
    module ControlMethods
      def control(name, value) = Tree.mark(super, [:ctor, name, [value]])
    end

    # Operators and controls called on a pattern.
    module PatternMethods
      { :+ => "+", :- => "-", :* => "*", :>> => "#" }.each do |op, ebb|
        define_method(op) { |other| Tree.mark(super(other), [:infix, ebb, self, other]) }
      end

      # Operators Ebb has as functions rather than infix.
      { :/ => :div, :% => :mod, :** => :pow }.each do |op, fn|
        define_method(op) { |other| Tree.mark(super(other), [:call, fn, [other], self]) }
      end

      # pat.add(3), pat.set(gain: 0.5) ...
      (Operators::OPS.keys - %i[and or func]).each do |op|
        define_method(op) do |*args| # no argument: pat.add.squeeze(...)
          result = super(*args)
          args.size == 1 ? Tree.mark(result, [:call, op, args, self]) : result
        end
      end

      def sew(bools, other) = Tree.mark(super, [:call, :sew, [bools, other], self])
      def stitch(bools, other) = Tree.mark(super, [:call, :stitch, [bools, other], self])

      Controls.all.each do |meth, name|
        define_method(meth) do |*args|
          result = super(*args)
          case args.size
          when 0 then Tree.mark(result, [:ctor, name, [self]]) # "bd sn".s
          when 1 then Tree.mark(result, [:call, name, args, self])
          else result
          end
        end
      end
    end

    # add(12), as a function for every(2, add(12)).
    module DSLMethods
      (Operators::OPS.keys - %i[and or func]).each do |op|
        define_method(op) do |*args|
          result = super(*args)
          args.size == 1 ? Tree.mark(result, [:partial, op, args]) : result
        end
      end
    end
  end

  DSL.prepend(TreeRecording::DSLMethods)
  singleton_class.prepend(TreeRecording::PlinkMethods)
  Controls.singleton_class.prepend(TreeRecording::ControlMethods)
  Pattern.prepend(TreeRecording::PatternMethods)
end
