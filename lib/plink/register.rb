# frozen_string_literal: true

# This file is part of Plink, a Ruby port of the Strudel / TidalCycles pattern language.
# Ported from Strudel <https://codeberg.org/uzu/strudel> (packages/pattern), (C) Strudel contributors,
# and TidalCycles <https://codeberg.org/uzu/tidal>, (C) Tidal contributors.
#
# Plink is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

module Plink
  # Top-level functions (`fast(2, "a b")`, `rev`, `s("bd")` ...). Extend
  # an object with this module to use the DSL without a receiver.
  module DSL; end

  class << self
    # Registry of registered function names, for docs and the REPL.
    def registry = (@registry ||= {})

    # Registers a pattern function.
    #
    # The block takes 0 or more arguments, then the pattern being
    # transformed as its *last* argument. This defines:
    #
    # * Pattern#name(*args)  - arguments are patternified (reified and joined)
    # * Pattern#_name(*args) - raw version, arguments passed through as-is
    # * DSL#name(*args, pat) - top-level function; with the pattern left off
    #   it returns a lambda (pattern -> pattern), so `every(3, fast(2))` works.
    #
    # A block passed to the generated methods is appended as the last
    # argument, so functions taking a function also take a block:
    # `pat.every(3) { it.rev }`.
    def register(names, patternify: true, preserve_steps: false, join: :inner_join, &fn)
      names = Array(names).map(&:to_sym)
      arity = fn.parameters.count { |kind, _| %i[req opt].include?(kind) }
      raise ArgumentError, "register(#{names.first}) block needs at least the pattern argument" if arity.zero?

      pfunc = patternify ? joined_function(fn, arity, join) : unjoined_function(fn)
      raw = arity > 1 ? fn : nil
      if preserve_steps
        pfunc = preserving_steps(pfunc)
        raw &&= preserving_steps(raw)
      end

      names.each { |name| define(name, pfunc, raw, arity, names.first) }
      registry[names.first] = { aliases: names.drop(1), arity: }
      names.first
    end

    private

    # +canon+ is the name recorded for Pattern#to_tree (see tree.rb).
    def define(name, pfunc, raw, arity, canon)
      nargs = arity - 1
      Pattern.define_method(name) do |*args, &blk|
        args << blk if blk
        unless args.size == nargs
          raise ArgumentError, "#{name}: expected #{nargs} argument#{'s' unless nargs == 1}, got #{args.size}"
        end

        Tree.mark(pfunc.call(*args, self), [:call, canon, args, self])
      end

      if raw
        Pattern.define_method(:"_#{name}") do |*args, &blk|
          args << blk if blk
          raw.call(*args, self)
        end
      end

      DSL.define_method(name) do |*args, &blk|
        args << blk if blk
        if args.size == arity
          Plink.reify(args.pop).public_send(name, *args)
        elsif args.size == nargs
          Tree.mark(->(pat) { Plink.reify(pat).public_send(name, *args) }, [:partial, canon, args])
        else
          raise ArgumentError, "#{name}: expected #{nargs} or #{arity} arguments, got #{args.size}"
        end
      end
    end

    def preserving_steps(func)
      lambda do |*args|
        pat = args.last
        func.call(*args).set_steps(pat.steps)
      end
    end

    def unjoined_function(fn)
      ->(*args) { fn.call(*args.map { Plink.reify_arg(it) }) }
    end

    def joined_function(fn, arity, join)
      lambda do |*raw_args|
        pat = Plink.reify(raw_args.pop)
        next fn.call(pat) if arity == 1

        args = raw_args.map { Plink.reify_arg(it) }
        if args.all?(&:pure?)
          result = fn.call(*args.map(&:pure_value), pat)
          locs = args.filter_map(&:pure_loc)
          next result if locs.empty?

          next result.with_context { |c| c.merge(locations: (c[:locations] || []) + locs) }
        end

        first, *rest = args
        acc = first.fmap { [it] }
        rest.each { |p| acc = acc.fmap { |list| ->(v) { list + [v] } }.app_left(p) }
        acc.fmap { |vals| fn.call(*vals, pat) }.public_send(join)
      end
    end
  end
end
