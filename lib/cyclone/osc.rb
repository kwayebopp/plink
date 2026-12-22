# frozen_string_literal: true

# This file is part of Cyclone, a Ruby port of the Strudel / TidalCycles pattern language.
# Ported from Strudel <https://codeberg.org/uzu/strudel> (packages/pattern), (C) Strudel contributors,
# and TidalCycles <https://codeberg.org/uzu/tidal>, (C) Tidal contributors.
#
# Cyclone is free software: you can redistribute it and/or modify it under the terms of the
# GNU Affero General Public License as published by the Free Software Foundation, either
# version 3 of the License, or (at your option) any later version. See LICENSE.

require "socket"

module Cyclone
  # Minimal OSC 1.0 encoder and UDP sender (no dependencies).
  module OSC
    NTP_EPOCH_OFFSET = 2_208_988_800 # seconds from 1900-01-01 to 1970-01-01
    IMMEDIATELY = [0, 1].freeze

    module_function

    def pad(bytes) = bytes + ("\0" * (4 - (bytes.bytesize % 4)))

    def string(s) = pad(s.to_s.b)

    def blob(b)
      b = b.b
      [b.bytesize].pack("N") + b + ("\0" * ((4 - (b.bytesize % 4)) % 4))
    end

    def tag_and_data(arg)
      case arg
      when Integer
        arg.between?(-(2**31), (2**31) - 1) ? ["i", [arg].pack("l>")] : ["h", [arg].pack("q>")]
      when Float then ["f", [arg].pack("g")]
      when Rational then ["f", [arg.to_f].pack("g")]
      when String, Symbol then ["s", string(arg)]
      when true then ["T", ""]
      when false then ["F", ""]
      when nil then ["N", ""]
      when Blob then ["b", blob(arg.data)]
      else ["s", string(arg.to_s)]
      end
    end

    Blob = Struct.new(:data)

    def message(address, *args)
      tags = +","
      data = +"".b
      args.each do |a|
        t, d = tag_and_data(a)
        tags << t
        data << d
      end
      string(address) + string(tags) + data
    end

    # NTP timetag [seconds, fraction] for a Unix time in (float) seconds.
    def timetag(unix_time)
      return IMMEDIATELY if unix_time.nil?

      secs = unix_time.floor
      frac = ((unix_time - secs) * (2**32)).round.clamp(0, (2**32) - 1)
      [secs + NTP_EPOCH_OFFSET, frac]
    end

    def bundle(unix_time, *messages)
      out = string("#bundle") + timetag(unix_time).pack("NN")
      messages.each { |m| out << [m.bytesize].pack("N") << m }
      out
    end

    # Decodes a message (for tests and debugging). Returns [address, args].
    def decode_message(bytes)
      pos = 0
      read_str = lambda do
        e = bytes.index("\0", pos)
        s = bytes[pos...e]
        pos = (e + 4) & ~3
        s
      end
      address = read_str.call
      tags = read_str.call.delete_prefix(",")
      args = tags.chars.map do |t|
        case t
        when "i" then bytes[pos, 4].unpack1("l>").tap { pos += 4 }
        when "h" then bytes[pos, 8].unpack1("q>").tap { pos += 8 }
        when "f" then bytes[pos, 4].unpack1("g").tap { pos += 4 }
        when "s" then read_str.call
        when "T" then true
        when "F" then false
        when "N" then nil
        when "b"
          len = bytes[pos, 4].unpack1("N")
          pos += 4
          bytes[pos, len].tap { pos += (len + 3) & ~3 }
        end
      end
      [address, args]
    end

    # Decodes a bundle into [unix_time, [[address, args], ...]].
    def decode_bundle(bytes)
      raise ArgumentError, "not a bundle" unless bytes.start_with?("#bundle\0")

      secs, frac = bytes[8, 8].unpack("NN")
      time = secs - NTP_EPOCH_OFFSET + (frac.to_f / (2**32))
      pos = 16
      msgs = []
      while pos < bytes.bytesize
        len = bytes[pos, 4].unpack1("N")
        msgs << decode_message(bytes[pos + 4, len])
        pos += 4 + len
      end
      [time, msgs]
    end

    class Client
      attr_reader :host, :port

      def initialize(host = "127.0.0.1", port = 57_120)
        @host = host
        @port = port
        @socket = UDPSocket.new
      end

      def send_raw(bytes) = @socket.send(bytes, 0, @host, @port)
      def send_message(address, *) = send_raw(OSC.message(address, *))
      def send_bundle(time, *messages) = send_raw(OSC.bundle(time, *messages))
      def close = @socket.close
    end
  end
end
