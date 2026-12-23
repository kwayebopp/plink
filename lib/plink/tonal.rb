# frozen_string_literal: true

# This file is part of Plink, a Ruby port of the Strudel / TidalCycles pattern language.
# Ported from Strudel <https://codeberg.org/uzu/strudel> (packages/pattern), (C) Strudel contributors,
# and TidalCycles <https://codeberg.org/uzu/tidal>, (C) Tidal contributors.
#
# Plink is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

module Plink
  # Note names and chords, Tidal-style: "c" is 0, "c5" is 0, "a4" is -3,
  # "cs" / "c#" sharp, "eb" / "ef" flat; chords as "c'maj", "e4'min7".
  module Tonal
    module_function

    LETTERS = { "c" => 0, "d" => 2, "e" => 4, "f" => 5, "g" => 7, "a" => 9, "b" => 11 }.freeze
    NOTE_RE = /\A([a-gA-G])((?:[s#]|f|b)*)(-?\d+)?\z/

    CHORDS = {
      major: [0, 4, 7], aug: [0, 4, 8], six: [0, 4, 7, 9], six_nine: [0, 4, 7, 9, 14],
      major7: [0, 4, 7, 11], major9: [0, 4, 7, 11, 14], add9: [0, 4, 7, 14], major11: [0, 4, 7, 11, 14, 17],
      add11: [0, 4, 7, 17], major13: [0, 4, 7, 11, 14, 21], add13: [0, 4, 7, 21],
      dom7: [0, 4, 7, 10], dom9: [0, 4, 7, 14], dom11: [0, 4, 7, 17], dom13: [0, 4, 7, 21],
      seven_flat5: [0, 4, 6, 10], seven_sharp5: [0, 4, 8, 10], seven_flat9: [0, 4, 7, 10, 13],
      nine: [0, 4, 7, 10, 14], eleven: [0, 4, 7, 10, 14, 17], thirteen: [0, 4, 7, 10, 14, 17, 21],
      minor: [0, 3, 7], diminished: [0, 3, 6], minor_sharp5: [0, 3, 8], minor6: [0, 3, 7, 9],
      minor_six_nine: [0, 3, 9, 7, 14], minor7_flat5: [0, 3, 6, 10], minor_major7: [0, 3, 7, 11],
      diminished7: [0, 3, 6, 9], minor7: [0, 3, 7, 10], minor7_flat9: [0, 3, 7, 10, 13],
      minor7_sharp9: [0, 3, 7, 10, 14], minor9: [0, 3, 7, 10, 14], minor11: [0, 3, 7, 10, 14, 17],
      minor13: [0, 3, 7, 10, 14, 17, 21], one: [0], five: [0, 7], sus2: [0, 2, 7], sus4: [0, 5, 7],
      seven_sus2: [0, 2, 7, 10], seven_sus4: [0, 5, 7, 10], nine_sus4: [0, 5, 7, 10, 14],
      seven_flat10: [0, 4, 7, 10, 15], nine_sharp5: [0, 1, 13], minor9_sharp5: [0, 1, 14],
      seven_sharp5_flat9: [0, 4, 8, 10, 13], minor7_sharp5: [0, 3, 8, 10],
      eleven_sharp: [0, 4, 7, 10, 14, 18], minor11_sharp: [0, 3, 7, 10, 14, 18]
    }.freeze

    ALIASES = {
      maj: :major, M: :major, plus: :aug, sharp5: :aug, six9: :six_nine, sixby9: :six_nine, m6by9: :minor_six_nine,
      maj7: :major7, M7: :major7, maj9: :major9, M9: :major9, maj11: :major11, M11: :major11,
      maj13: :major13, M13: :major13, "7": :dom7, "7f5": :seven_flat5, "7s5": :seven_sharp5,
      "7f9": :seven_flat9, "9": :nine, "11": :eleven, "13": :thirteen, min: :minor, m: :minor,
      dim: :diminished, mS5: :minor_sharp5, msharp5: :minor_sharp5, min6: :minor6, m6: :minor6,
      m69: :minor_six_nine, min69: :minor_six_nine, m7f5: :minor7_flat5, min7flat5: :minor7_flat5,
      mmaj7: :minor_major7, dim7: :diminished7, min7: :minor7, m7: :minor7, m7f9: :minor7_flat9,
      m7s9: :minor7_sharp9, min9: :minor9, m9: :minor9, min11: :minor11, m11: :minor11,
      min13: :minor13, m13: :minor13, "1": :one, "5": :five, "7sus2": :seven_sus2,
      "7sus4": :seven_sus4, "9sus4": :nine_sus4, "7f10": :seven_flat10, "9s5": :nine_sharp5,
      m9s5: :minor9_sharp5, "7s5f9": :seven_sharp5_flat9, m7s5: :minor7_sharp5, "11s": :eleven_sharp,
      m11s: :minor11_sharp
    }.freeze

    def chord_table = (@chord_table ||= CHORDS.merge(ALIASES.transform_values { CHORDS.fetch(it) }))

    # "c" -> 0, "a5" -> 9, "e4" -> -8, "cs" -> 1, 7 -> 7, other strings unchanged.
    def note_num(x)
      return x unless x.is_a?(String)

      m = NOTE_RE.match(x) or return x
      mods = m[2].chars.sum { |c| %w[s #].include?(c) ? 1 : -1 }
      LETTERS.fetch(m[1].downcase) + mods + ((m[3] ? m[3].to_i - 5 : 0) * 12)
    end

    # Semitones above the root => chord degree, for 'noN. (In dim7, 9 is the 7th.)
    DEGREES = {
      0 => 1, 2 => 2, 3 => 3, 4 => 3, 5 => 4, 6 => 5, 7 => 5, 8 => 5, 9 => 6, 10 => 7, 11 => 7,
      13 => 9, 14 => 9, 15 => 9, 17 => 11, 18 => 11, 20 => 13, 21 => 13
    }.freeze

    # "c'maj" -> [0, 4, 7]; nil when not a chord. Modifiers apply left to right:
    # 'i 'ii (inversions), 'o (open), '5 (number of notes), 'd2 (the 2nd note
    # from the top drops an octave) and 'no5 (leaves out the 5th).
    def chord(x)
      return nil unless x.is_a?(String) && x.include?("'")

      root, name, *mods = x.split("'")
      offsets = chord_table[name.to_sym] or return nil
      r = note_num(root)
      r = 0 unless r.is_a?(Numeric)
      degrees = offsets.equal?(CHORDS[:diminished7]) ? DEGREES.merge(9 => 7) : DEGREES
      # Notes carry their degree along, so 'no1 finds the root wherever it went.
      notes = offsets.map { [it + r, degrees[it]] }
      mods.reduce(notes) { |ns, mod| modify_chord(ns, mod) }.map(&:first)
    end

    def modify_chord(notes, mod)
      case mod
      when /\Ai+\z/ then mod.size.times.reduce(notes) { |ns, _| ns.drop(1) + [shift(ns.first, 12)] }
      when /\Ao\z/ then notes.size > 2 ? [shift(notes.first, -12), *notes.drop(1)] : notes
      when /\A\d+\z/ then (0...mod.to_i).map { |i| shift(notes[i % notes.size], 12 * (i / notes.size)) }
      when /\Ad\d+\z/ then drop_voice(notes, mod[1..].to_i)
      when /\Ano\d+\z/
        rest = notes.reject { |_, degree| degree == mod[2..].to_i }
        rest.empty? ? notes : rest
      else notes
      end
    end

    def drop_voice(notes, voice)
      return notes unless voice.between?(1, notes.size)

      notes = by_pitch(notes)
      notes[-voice] = shift(notes[-voice], -12)
      by_pitch(notes)
    end

    def shift((pitch, degree), semitones) = [pitch + semitones, degree]

    # Equal pitches keep their order.
    def by_pitch(notes) = notes.each_with_index.sort_by { |(pitch, _), i| [pitch, i] }.map(&:first)
  end

  # Expands chord names to stacked notes and note names to numbers.
  register(%i[to_notes], patternify: false, preserve_steps: true) do |pat|
    pat.fmap do |v|
      if (notes = Tonal.chord(v)) then Plink.stack(*notes)
      else Plink.pure(Tonal.note_num(v))
      end
    end.squeeze_join
  end

  # Maps scale degrees to semitones: n("0 2 4").scale(:minor), or with a
  # root, scale("c4:minor") / scale("e:dorian").
  register(:scale, preserve_steps: true) do |name, pat|
    root, sname =
      if name.is_a?(Array) then name.map(&:to_s)
      elsif name.to_s.include?(":") then name.to_s.split(":", 2)
      else [nil, name.to_s]
      end
    steps = SCALES.fetch(sname.to_sym) { raise ArgumentError, "unknown scale #{name.inspect}" }
    offset = root ? Tonal.note_num(root) : 0
    degree = lambda do |v|
      i = Operators.numeric(v).to_i
      offset + steps[i % steps.size] + (12 * i.div(steps.size))
    end
    pat.fmap do |v|
      next degree.call(v) unless v.is_a?(Hash)

      key = v.key?(:note) ? :note : :n
      v.key?(key) ? v.merge(key => degree.call(v[key])) : v
    end
  end

  module DSL
    def scale_names = SCALES.keys
    def chord_names = Tonal.chord_table.keys
  end

  SCALES = {
    major: [0, 2, 4, 5, 7, 9, 11], ionian: [0, 2, 4, 5, 7, 9, 11], dorian: [0, 2, 3, 5, 7, 9, 10],
    phrygian: [0, 1, 3, 5, 7, 8, 10], lydian: [0, 2, 4, 6, 7, 9, 11], mixolydian: [0, 2, 4, 5, 7, 9, 10],
    minor: [0, 2, 3, 5, 7, 8, 10], aeolian: [0, 2, 3, 5, 7, 8, 10], locrian: [0, 1, 3, 5, 6, 8, 10],
    harmonic_minor: [0, 2, 3, 5, 7, 8, 11], melodic_minor: [0, 2, 3, 5, 7, 9, 11],
    major_pentatonic: [0, 2, 4, 7, 9], minor_pentatonic: [0, 3, 5, 7, 10], pentatonic: [0, 2, 4, 7, 9],
    blues: [0, 3, 5, 6, 7, 10], whole: [0, 2, 4, 6, 8, 10], chromatic: (0..11).to_a,
    ritusen: [0, 2, 5, 7, 9], egyptian: [0, 2, 5, 7, 10], hirajoshi: [0, 2, 3, 7, 8], iwato: [0, 1, 5, 6, 10]
  }.freeze
end
