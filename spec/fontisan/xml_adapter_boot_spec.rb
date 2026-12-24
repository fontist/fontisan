# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"

# The XML adapter is chosen while lib/fontisan.rb loads, so each case boots
# the real file in a child Ruby. Bundler's environment is inherited, so the
# child sees this bundle; -I puts the repository's lib ahead of any
# installed fontisan.
RSpec.describe "XML adapter selection at boot" do
  def booted_adapter(prelude = nil)
    script = <<~RUBY
      require "lutaml/model"
      #{prelude}
      require "fontisan"
      adapter = Lutaml::Model::Config.instance.xml_adapter
      puts "ADAPTER=\#{adapter.respond_to?(:engine_name) ? adapter.engine_name : adapter}"
    RUBY

    lib = File.expand_path("../lib", __dir__)
    out, status = Open3.capture2e(RbConfig.ruby, "-I", lib, "-e", script)
    expect(status).to be_success, out
    out[/ADAPTER=(.*)/, 1].to_s.downcase
  end

  it "selects leptris when its library loads and lutaml-model knows it" do
    skip "leptris is not in this bundle" unless Gem.loaded_specs.key?("leptris")
    # Ruby 4.1 has no leptris native layer yet; moxml's leptris adapter
    # needs it, so the boot probe must pick the next engine there.
    begin
      require "leptris"
    rescue LoadError
      skip "leptris native layer is unavailable"
    end
    unless defined?(Leptris::XML::NativeNode)
      skip "leptris native layer is unavailable"
    end

    expect(booted_adapter).to eq("leptris")
  end

  it "falls back to the next adapter lutaml-model knows" do
    # lutaml-model before 0.8.158 has no leptris adapter and raises when
    # the configuration is given one.
    reject_leptris = <<~RUBY
      Lutaml::Model::Config.instance.class.prepend(Module.new do
        def xml_adapter_type=(adapter)
          raise ArgumentError, "Unknown adapter: :leptris" if adapter == :leptris

          super
        end
      end)
    RUBY

    expected = Gem.loaded_specs.key?("nokogiri") ? "nokogiri" : "rexml"
    expect(booted_adapter(reject_leptris)).to eq(expected)
  end

  it "falls back to rexml when neither library loads" do
    hide_libraries = <<~RUBY
      module Kernel
        alias_method :__boot_require, :require

        def require(name)
          raise LoadError, "hidden for the test" if %w[leptris nokogiri].include?(name.to_s)

          __boot_require(name)
        end
      end
    RUBY

    expect(booted_adapter(hide_libraries)).to eq("rexml")
  end
end
