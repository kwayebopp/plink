# frozen_string_literal: true

# This file is part of Plink, a Ruby port of the Strudel / TidalCycles pattern language.
# Ported from Strudel <https://codeberg.org/uzu/strudel> (packages/pattern), (C) Strudel contributors,
# and TidalCycles <https://codeberg.org/uzu/tidal>, (C) Tidal contributors.
#
# Plink is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

module Plink
  # Controls build patterns of hashes (the parameters sent to SuperDirt):
  #
  #   s("bd*2 sn")              # => {s: "bd"} ...
  #   s("bd:3")                 # => {s: "bd", n: 3}
  #   s("bd*4").n("0 .. 3").room(0.3)
  #   ctrl(s: "bd*2 sn", speed: "1 2", room: 0.3)   # structure from the first key
  module Controls
    NAMES = %i[
      s n note accelerate amp attack bandf bandq begin binshift ccn ccv channel clhatdecay coarse comb control
      cps crush ctranspose cut cutoff cutoffegint decay degree delay delayfeedback delaytime detune distort djf
      dry dur end enhance expression fadeInTime fadeTime frameRate frames freq fshift fshiftnote fshiftphase gain
      gate harmonic hatgrain hbrick hcutoff hold hours hresonance imag kcutoff krush lagogo lbrick lclap lclaves
      lclhat lcrash legato leslie lfo lfocutoffint lfodelay lfoint lfopitchint lfoshape lfosync lhitom lkick
      llotom lock loop lophat lrate lsize lsnare midibend midichan midicmd miditouch minutes modwheel mtranspose
      nudge octave octaveR octer octersub octersubsub offset ophatdecay orbit overgain overshape pan panorient
      panspan pansplay panwidth partials phaserdepth phaserrate pitch1 pitch2 pitch3 polyTouch portamento
      progNum rate real release resonance ring ringdf ringf room sagogo sclap sclaves scram scrash seconds
      semitone shape size slide smear songPtr speed squiz stepsPerOctave stutterdepth stuttertime sustain
      sustainpedal timescale timescalewin tomdecay tremolodepth tremolorate triode tsdelay uid unit val
      vcfegint vcoegint velocity voice vowel waveloss xsdelay bank clip duration color
    ].freeze

    ALIASES = {
      sound: :s, lpf: :cutoff, ctf: :cutoff, hpf: :hcutoff, lpq: :resonance, res: :resonance, hpq: :hresonance,
      bpf: :bandf, bpq: :bandq, sz: :size, dt: :delaytime, dfb: :delayfeedback, att: :attack, rel: :release,
      sus: :sustain, dec: :decay, vel: :velocity, accel: :accelerate, legato: :legato, number: :n,
      phasr: :phaserrate, phasdp: :phaserdepth, tremr: :tremolorate, tremdp: :tremolodepth, dist: :distort,
      lpenv: :cutoffegint, voi: :voice, up: :note, colour: :color
    }.freeze

    # Names that can't be top-level methods (Ruby keywords, Kernel methods we
    # don't want to shadow). They still work as Pattern methods and as keys
    # in ctrl(...) / d1(...).
    NO_TOPLEVEL = %i[begin end loop].freeze

    module_function

    def all = NAMES.to_h { [it, it] }.merge(ALIASES)

    # Turns raw values into a control hash for +name+.
    def to_value(name, v)
      case name
      when :s
        case v
        when Array then { s: v[0], n: v[1] }.compact
        when String then v.include?(":") ? (a, b = v.split(":", 2)) && { s: a, n: Mini.value(b) } : { s: v }
        when Hash then v
        else { s: v }
        end
      when :n, :note
        v.is_a?(Hash) ? v : { name => Tonal.note_num(v) }
      else
        v.is_a?(Hash) ? v : { name => v }
      end
    end

    # Returns +name+. Warns when it isn't a known control but is close to
    # one (a typo); other unknown names may be a custom synth's parameters.
    def check_name(name)
      guess = DidYouMean::SpellChecker.new(dictionary: all.keys).correct(name).first
      Plink.warn_once([:control, name], "unknown control :#{name} (did you mean :#{guess}?)") if guess
      name
    end

    def control(name, value)
      pat = Plink.reify(value)
      pat = pat.to_notes if %i[n note].include?(name)
      pat.fmap do |v|
        check_control_map(name, v) if v.is_a?(Hash) && SOUND_KEYS.include?(name)
        to_value(name, v)
      end
    end

    SOUND_KEYS = %i[s n note].freeze

    # s(...) given control maps without a sound, usually from a misplaced
    # parenthesis: s("hh*8".gain(0.8)) instead of s("hh*8").gain(0.8). It
    # raises, so d1 keeps the slot's working pattern.
    def check_control_map(name, v)
      return if v.key?(name)

      wanted = name == :s ? "sound names" : "numbers"
      raise ArgumentError, "#{name}(...) got a control map #{v.inspect} instead of #{wanted}; " \
                           "check the parentheses, e.g. #{name}(\"...\").gain(0.8)"
    end
  end

  class << self
    # A control pattern from keyword arguments; structure comes from the first.
    def ctrl(hash = nil, **kw)
      kw = (hash || {}).merge(kw)
      raise ArgumentError, "ctrl: give at least one control, e.g. ctrl(s: \"bd\")" if kw.empty?

      names = Controls.all
      pats = kw.map do |k, v|
        name = names.fetch(k.to_sym) { Controls.check_name(k.to_sym) }
        Controls.control(name, v)
      end
      pats.drop(1).reduce(pats.first) { |acc, p| acc.set_in(p) }
    end
  end

  class Pattern
    Controls.all.each do |meth, name|
      define_method(meth) do |*args|
        return fmap { Controls.to_value(name, it) } if args.empty?
        raise ArgumentError, "#{meth}: expected 1 argument, got #{args.size}" unless args.size == 1

        set_in(Controls.control(name, args.first))
      end
    end
  end

  module DSL
    Controls.all.each do |meth, name|
      next if Controls::NO_TOPLEVEL.include?(meth)

      define_method(meth) { |value| Controls.control(name, value) }
    end

    def ctrl(hash = nil, **) = Plink.ctrl(hash, **)
    def note_num(x) = Tonal.note_num(x)
    def chord(x) = Tonal.chord(x)
  end
end
