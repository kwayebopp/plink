# frozen_string_literal: true

# This file is part of Plink, a Ruby port of the Strudel / TidalCycles pattern language.
# Ported from Strudel <https://codeberg.org/uzu/strudel> (packages/pattern), (C) Strudel contributors,
# and TidalCycles <https://codeberg.org/uzu/tidal>, (C) Tidal contributors.
#
# Plink is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

module Plink
  module Operators
    module_function

    def num?(x) = x.is_a?(Numeric)

    def numeric(x)
      return x unless x.is_a?(String)

      Float(x, exception: false)&.then { it == it.to_i && !x.include?(".") ? it.to_i : it } || x
    end

    def arith(op)
      lambda do |a, b|
        a = numeric(a)
        b = numeric(b)
        if op == :+ && !(num?(a) && num?(b))
          "#{a}#{b}"
        else
          a.public_send(op, b)
        end
      end
    end

    OPS = {
      set: ->(_a, b) { b },
      keep: ->(a, _b) { a },
      keepif: ->(a, b) { Plink.truthy?(b) ? a : nil },
      add: arith(:+),
      sub: arith(:-),
      mul: arith(:*),
      div: lambda { |a, b|
        a = numeric(a)
        b = numeric(b)
        if a.is_a?(Integer) && b.is_a?(Integer)
          Rational(a, b).then { it.denominator == 1 ? it.to_i : it.to_f }
        else
          a / b
        end
      },
      mod: arith(:%),
      pow: arith(:**),
      band: arith(:&), bor: arith(:|), bxor: arith(:^),
      blshift: arith(:<<), brshift: arith(:>>),
      lt: ->(a, b) { a < b }, gt: ->(a, b) { a > b },
      lte: ->(a, b) { a <= b }, gte: ->(a, b) { a >= b },
      eq: ->(a, b) { a == b }, ne: ->(a, b) { a != b },
      and: ->(a, b) { Plink.truthy?(a) ? b : a }, or: ->(a, b) { Plink.truthy?(a) ? a : b },
      func: ->(a, b) { b.call(a) }
    }.freeze

    NOTE_KEYS = %i[note n].freeze

    # Applies +op+ to two values; hashes are combined key-wise (union, with
    # +op+ applied to keys found on both sides). A plain number meeting a
    # control map applies to its note (or n): `n("0 2") + 12` transposes.
    def compose(a, b, op)
      if a.is_a?(Hash) && b.is_a?(Numeric) && (key = NOTE_KEYS.find { a.key?(it) })
        return a.merge(key => op.call(a[key], b))
      end
      if b.is_a?(Hash) && a.is_a?(Numeric) && (key = NOTE_KEYS.find { b.key?(it) })
        return b.merge(key => op.call(a, b[key]))
      end

      if a.is_a?(Hash) || b.is_a?(Hash)
        a = { value: a } unless a.is_a?(Hash)
        b = { value: b } unless b.is_a?(Hash)
        return a.merge(b) { |_k, x, y| op.call(x, y) }
      end
      op.call(a, b)
    end

    ALIGNMENTS = {
      in: ->(pat, other, f) { pat.fmap(&f).app_left(Plink.reify(other)) },
      out: ->(pat, other, f) { pat.fmap(&f).app_right(Plink.reify(other)) },
      mix: ->(pat, other, f) { pat.fmap(&f).app_both(Plink.reify(other)) },
      squeeze: lambda { |pat, other, f|
        o = Plink.reify(other)
        pat.fmap do |a|
          o.fmap do |b|
            f.call(a).call(b)
          end
        end.squeeze_join
      },
      squeeze_out: lambda { |pat, other, f|
        Plink.reify(other).fmap { |a| pat.fmap { |b| f.call(b).call(a) } }.squeeze_join
      },
      reset: ->(pat, other, f) { Plink.reify(other).fmap { |b| pat.fmap { |a| f.call(a).call(b) } }.reset_join },
      restart: ->(pat, other, f) { Plink.reify(other).fmap { |b| pat.fmap { |a| f.call(a).call(b) } }.restart_join },
      poly: lambda { |pat, other, f|
        o = Plink.reify(other)
        pat.fmap { |b| o.fmap { |a| f.call(a).call(b) } }.poly_join
      }
    }.freeze

    class << self
      attr_accessor :default_alignment
    end
    self.default_alignment = :in

    # Returned by `pat.add` (no args): pick the alignment with
    # `pat.add.out(3)`, `pat.add.squeeze("1 2")`, ...
    class Aligned
      def initialize(pat, name)
        @pat = pat
        @name = name
      end

      ALIGNMENTS.each_key do |how|
        define_method(how) { |other| @pat.public_send(:"#{@name}_#{how}", other) }
      end
      alias squeezein squeeze
      alias squeezeout squeeze_out

      def call(other) = @pat.public_send(@name, other)
      def inspect = "#<#{@name} alignment of #{@pat.inspect}>"
    end
  end

  class Pattern
    Operators::OPS.each do |op, fn|
      define_method(:"_#{op}") { |value| fmap { Operators.compose(it, value, fn) } }

      Operators::ALIGNMENTS.each do |how, align|
        define_method(:"#{op}_#{how}") do |other|
          # keepif only filters: it never merges b's value into a (Strudel does the same).
          if op == :keepif
            align.call(self, other, ->(a) { ->(b) { fn.call(a, b) } }).remove_nils
          else
            align.call(self, other, ->(a) { ->(b) { Operators.compose(a, b, fn) } })
          end
        end
      end

      define_method(op) do |*args|
        return Operators::Aligned.new(self, op) if args.empty?
        raise ArgumentError, "#{op}: expected 1 argument, got #{args.size}" unless args.size == 1

        public_send(:"#{op}_#{Operators.default_alignment}", args.first)
      end
    end

    # pat.in(x), pat.out(x), pat.mix(x)... are `set` with that alignment.
    Operators::ALIGNMENTS.each_key do |how|
      define_method(how) { |other| set_public(how, other) }
    end

    def set_public(how, other) = public_send(:"set_#{how}", other)
    private :set_public

    # Structure from +other+, keeping only truthy events.
    def struct(other) = keepif_out(other)
    def struct_all(other) = keep_out(other)
    def mask(other) = keepif_in(other)
    def mask_all(other) = keep_in(other)
    def reset(other) = keepif_reset(other)
    def reset_all(other) = keep_reset(other)
    def restart(other) = keepif_restart(other)
    def restart_all(other) = keep_restart(other)

    # Ruby operators. Structure comes from the left (Tidal's `|+`, `#` ...).
    def +(other) = add_in(other)
    def -(other) = sub_in(other)
    def *(other) = mul_in(other)
    def /(other) = div_in(other)
    def %(other) = mod_in(other)
    def **(other) = pow_in(other)
    # Negates numbers; on control maps, inverts the note around C (mirror(0)).
    def -@ = mirror(0)

    # `a >> b`: structure from a, values from b (Tidal's `#` / `|>`).
    def >>(other) = set_in(other)
    # `a << b`: structure from b, values from a (Tidal's `<|`).
    def <<(other) = keep_out(other)
    # `a | b`: stack.
    def |(other) = Plink.stack(self, other)

    def coerce(other) = [Plink.reify(other), self]
  end

  module DSL
    # Top-level operators: `add(3, "0 1")` is `reify("0 1").add(3)`;
    # `add(3)` returns a function, for `every(2, add(12))`.
    (Operators::OPS.keys - %i[and or func]).each do |op|
      define_method(op) do |*args|
        case args.size
        when 2 then Plink.reify(args[1]).public_send(op, args[0])
        when 1 then ->(pat) { Plink.reify(pat).public_send(op, args[0]) }
        else raise ArgumentError, "#{op}: expected 1 or 2 arguments"
        end
      end
    end

    %i[struct mask].each do |name|
      define_method(name) do |*args|
        case args.size
        when 2 then Plink.reify(args[1]).public_send(name, args[0])
        when 1 then ->(pat) { Plink.reify(pat).public_send(name, args[0]) }
        else raise ArgumentError, "#{name}: expected 1 or 2 arguments"
        end
      end
    end
  end
end
