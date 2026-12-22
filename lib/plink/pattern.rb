# frozen_string_literal: true

# This file is part of Plink, a Ruby port of the Strudel / TidalCycles pattern language.
# Ported from Strudel <https://codeberg.org/uzu/strudel> (packages/pattern), (C) Strudel contributors,
# and TidalCycles <https://codeberg.org/uzu/tidal>, (C) Tidal contributors.
#
# Plink is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

module Plink
  class Pattern
    # Sentinel for "this pattern is not a pure value".
    NOT_PURE = Object.new.freeze

    attr_reader :steps, :pure_value, :pure_loc

    # +query+ is a callable taking a State and returning an Array of Haps.
    # +steps+ is the number of steps per cycle (Rational) or nil.
    def initialize(steps = nil, query = nil, &block)
      @query = query || block
      @steps = steps.nil? ? nil : Time.to_r(steps)
      @pure_value = NOT_PURE
      @pure_loc = nil
    end

    def query(state) = @query.call(state)

    def pure? = !@pure_value.equal?(NOT_PURE)

    # Internal: mark as a pure value (used by `pure` and register's fast path).
    def _set_pure(value, loc = nil)
      @pure_value = value
      @pure_loc = loc
      self
    end

    def steps? = !@steps.nil?

    def set_steps(steps)
      @steps = steps.nil? ? nil : Time.to_r(steps)
      self
    end

    def with_steps
      Pattern.new(@steps && yield(@steps), @query)
    end

    # -- querying ----------------------------------------------------------

    def query_span(b, e, controls = {})
      query(State.new(TimeSpan.new(b, e), controls))
    end
    alias query_arc query_span

    def first_cycle(with_context: false) = first_n_cycles(1, with_context:)

    def first_n_cycles(n, with_context: false)
      pat = with_context ? self : strip_context
      pat.query_span(0, n)
    end

    def first_cycle_values = first_cycle.map(&:value)

    def show_first_cycle
      first_cycle.map { |h| "#{Plink.show_value(h.value)}: #{Time.show(h.whole.begin)} - #{Time.show(h.whole.end)}" }
    end

    def inspect
      haps = first_cycle.sort_by { it.part.begin }
      "#<Pattern#{" steps=#{Time.show(@steps)}" if @steps} #{haps.join(' ')}>"
    end
    alias to_s inspect

    # -- structure-preserving transforms ---------------------------------

    def with_value(&)
      q = @query
      Pattern.new(@steps) { |st| q.call(st).map { |h| h.with_value(&) } }
    end

    def fmap(callable = nil, &fn)
      fn ||= callable
      with_value(&fn)
    end

    def with_state(&fn)
      q = @query
      Pattern.new { |st| q.call(fn.call(st)) }
    end

    def with_haps(&fn)
      q = @query
      Pattern.new(@steps) { |st| fn.call(q.call(st), st) }
    end

    def with_hap(&) = with_haps { |haps, _| haps.map(&) }

    def with_query_span(&)
      q = @query
      Pattern.new { |st| q.call(st.with_span(&)) }
    end

    def with_query_span_maybe(&fn)
      q = @query
      Pattern.new do |st|
        span = fn.call(st.span)
        span ? q.call(st.set_span(span)) : []
      end
    end

    def with_query_time(&)
      q = @query
      Pattern.new { |st| q.call(st.with_span { |sp| sp.with_time(&) }) }
    end

    def with_hap_span(&)
      q = @query
      Pattern.new { |st| q.call(st).map { |h| h.with_span(&) } }
    end

    def with_hap_time(&) = with_hap_span { |sp| sp.with_time(&) }

    def split_queries
      q = @query
      Pattern.new { |st| st.span.span_cycles.flat_map { |sp| q.call(st.set_span(sp)) } }
    end

    # -- context -------------------------------------------------------------

    def set_context(c) = with_hap { |h| h.set_context(c) }

    def with_context(&fn)
      r = with_hap { |h| h.set_context(fn.call(h.context)) }
      r._set_pure(@pure_value, @pure_loc) if pure?
      r
    end

    def strip_context = with_hap { |h| h.set_context(Hap::EMPTY) }

    # +at+ is the word's place in the source code, if known (see Source).
    def with_loc(start, stop, at: nil)
      loc = { start:, end: stop, at: }.compact
      r = with_context { |c| c.merge(locations: (c[:locations] || []) + [loc]) }
      r._set_pure(@pure_value, loc) if pure?
      r
    end

    # -- filtering -------------------------------------------------------

    def filter_haps(&)
      q = @query
      Pattern.new { |st| q.call(st).select(&) }
    end

    def filter_values(&test)
      q = @query
      Pattern.new(@steps) { |st| q.call(st).select { |h| test.call(h.value) } }
    end

    def remove_nils = filter_values { !it.nil? }
    def onsets_only = filter_haps(&:onset?)
    def discrete_only = filter_haps(&:discrete?)

    # -- applicative -----------------------------------------------------

    def app_whole(whole_fn, pat_val)
      pat_fn = self
      Pattern.new do |st|
        hap_fns = pat_fn.query(st)
        hap_vals = pat_val.query(st)
        hap_fns.flat_map do |hf|
          hap_vals.filter_map do |hv|
            part = hf.part.intersection(hv.part)
            next unless part

            Hap.new(whole_fn.call(hf.whole, hv.whole), part, hf.value.call(hv.value), hv.combine_context(hf))
          end
        end
      end
    end

    # Structure from both sides.
    def app_both(pat_val)
      whole_fn = ->(a, b) { a && b && a.intersection!(b) }
      app_whole(whole_fn, pat_val).set_steps(Time.lcm(pat_val.steps, @steps))
    end

    # Structure from the left.
    def app_left(pat_val)
      pat_fn = self
      Pattern.new(@steps) do |st|
        pat_fn.query(st).flat_map do |hf|
          pat_val.query(st.set_span(hf.whole_or_part)).filter_map do |hv|
            part = hf.part.intersection(hv.part)
            Hap.new(hf.whole, part, hf.value.call(hv.value), hv.combine_context(hf)) if part
          end
        end
      end
    end

    # Structure from the right.
    def app_right(pat_val)
      pat_fn = self
      Pattern.new(pat_val.steps) do |st|
        pat_val.query(st).flat_map do |hv|
          pat_fn.query(st.set_span(hv.whole_or_part)).filter_map do |hf|
            part = hf.part.intersection(hv.part)
            Hap.new(hv.whole, part, hf.value.call(hv.value), hv.combine_context(hf)) if part
          end
        end
      end
    end

    # -- monadic ---------------------------------------------------------------

    def bind_whole(choose_whole, &fn)
      pat_val = self
      Pattern.new do |st|
        pat_val.query(st).flat_map do |a|
          fn.call(a.value).query(st.set_span(a.part)).map do |b|
            Hap.new(choose_whole.call(a.whole, b.whole), b.part, b.value, a.combine_context(b))
          end
        end
      end
    end

    def bind(&) = bind_whole(->(a, b) { a && b && a.intersection!(b) }, &)
    def join = bind { it }
    def outer_bind(&) = bind_whole(->(a, _) { a }, &).set_steps(@steps)
    def outer_join = outer_bind { it }
    def inner_bind(&) = bind_whole(->(_, b) { b }, &)
    def inner_join = inner_bind { it }

    def reset_join(restart = false)
      pp = discrete_only
      Pattern.new do |st|
        pp.query(st).flat_map do |outer|
          shift = restart ? outer.whole.begin : Time.cycle_pos(outer.whole.begin)
          outer.value._late(shift).query(st).filter_map do |inner|
            part = inner.part.intersection(outer.part)
            next unless part

            Hap.new(inner.whole&.intersection(outer.whole), part, inner.value, outer.combine_context(inner))
          end
        end
      end
    end

    def restart_join = reset_join(true)

    def squeeze_join
      pp = discrete_only
      Pattern.new do |st|
        pp.query(st).flat_map do |outer|
          inner_pat = outer.value._focus_span(outer.whole_or_part)
          inner_pat.query(st.set_span(outer.part)).filter_map do |inner|
            whole = nil
            if inner.whole && outer.whole
              whole = inner.whole.intersection(outer.whole)
              next unless whole
            end
            part = inner.part.intersection(outer.part)
            next unless part

            Hap.new(whole, part, inner.value, inner.combine_context(outer))
          end
        end
      end
    end

    def squeeze_bind(&) = fmap(&).squeeze_join

    def poly_join
      outer_steps = @steps
      fmap { |p| p._extend(outer_steps / p.steps) }.outer_join
    end

    def poly_bind(&) = fmap(&).poly_join

    def sort_haps_by_part
      with_haps do |haps, _|
        haps.each_with_index
            .sort_by { |h, i| [h.part.begin, h.part.end, h.whole&.begin || 0, h.whole&.end || 0, i] }
            .map(&:first)
      end
    end

    # Merges touching fragments of the same event.
    def defragment_haps
      discrete_only.with_haps do |haps, _|
        haps = haps.dup
        result = []
        until haps.empty?
          a = haps.shift
          Kernel.loop do
            j = haps.index do |b|
              a.whole == b.whole && a.value == b.value && (a.part.begin == b.part.end || b.part.begin == a.part.end)
            end
            break unless j

            b = haps.delete_at(j)
            a = Hap.new(a.whole, TimeSpan.new([a.part.begin, b.part.begin].min, [a.part.end, b.part.end].max), a.value)
          end
          result << a
        end
        result
      end
    end

    # Ruby niceties
    def to_proc = method(:query).to_proc
  end

  def self.pattern?(x) = x.is_a?(Pattern)
end
