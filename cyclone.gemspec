# frozen_string_literal: true

require_relative "lib/cyclone/version"

Gem::Specification.new do |spec|
  spec.name = "cyclone"
  spec.version = Cyclone::VERSION
  spec.authors = ["kwayebopp"]

  spec.summary = "Live-code algorithmic music patterns in Ruby, after TidalCycles and Strudel"
  spec.description = "A Ruby port of the TidalCycles/Strudel pattern language with mini-notation, " \
                     "a native clock and OSC output to SuperDirt."
  spec.homepage = "https://github.com/kwayebopp/cyclone"
  spec.license = "AGPL-3.0-or-later"
  spec.required_ruby_version = ">= 4.0"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = spec.homepage
  spec.metadata["changelog_uri"] = "#{spec.homepage}/blob/main/CHANGELOG.md"
  spec.metadata["rubygems_mfa_required"] = "true"

  spec.files = Dir["lib/**/*.rb", "exe/*", "LICENSE", "README.md", "CHANGELOG.md"]
  spec.bindir = "exe"
  spec.executables = ["cyclone"]
  spec.require_paths = ["lib"]
end
