# frozen_string_literal: true

#                                                                     _____
#                         _____
#        _____
#       |     | <-----------------------|     | font body
#       |     |(font)                  |     |
#       |     |header                  |     |
#       |     |
#      \ \ \ \--> body data
#       | | | |
#       |_| |_|
#                          ^
#                          |
#                          ... meta data opposite the table headers
#                           data (instance variable bytes)
#                     ...
# Coupling rules:
#  - a trueType font is composed of only one header and all 15
#  - a head table has one of only two appearance... base and non zero top bit (mac format.k)
#  - The most critical tables are
#      - head       # header table
#      - hmtx       # metrics array
#      - post       # glyph names
#      - cmap       # unicode mappings
#      - /LOCA      # glyph offsets
#      - glyf       # glyph outlines
#    Without these you wouldn't be able to decode the font.
#  - the only two required tables are head and cmap

require "logger"
require "bindata"
require "zlib"
require "stringio"
require "tmpdir"
require "lutaml/model"
require "fontisan/ractor_support"

# The XML engine behind lutaml-model: leptris (pure-C99, precompiled
# everywhere) when its library loads AND the bundled lutaml-model knows it,
# then nokogiri if present, then REXML (stdlib). Both probes are
# load-bearing. The library probe: leptris's precompiled linux builds need
# glibc >= 2.34, and forcing the adapter on an older glibc would crash
# every boot — e.g. inside the rake-compiler-dock cross builds. The
# acceptance probe: the leptris adapter exists in lutaml-model only since
# 0.8.158, and a bundle may legally hold an older one (any 0.8.x satisfies
# fontisan; a rubyzip 2.3 pin elsewhere resolves lutaml-model to 0.8.14),
# where lutaml-model raises at configure time and took every boot down.
loadable = lambda do |library|
  require library
  # moxml's Leptris XML adapter talks to Leptris::XML::NativeNode, which
  # only exists when leptris's compiled native layer loaded. Ruby 4.1 has
  # no native_4_1 bundle yet (leptris falls back to FFI), so take the next
  # XML engine instead of an adapter that raises on every document edit.
  return false if library == "leptris" && !defined?(Leptris::XML::NativeNode)

  true
rescue LoadError
  false
end

accepted = lambda do |adapter|
  Lutaml::Model::Config.configure do |config|
    config.xml_adapter_type = adapter
  end
  true
rescue ArgumentError
  false
end

# [adapter, library to probe]; rexml is stdlib, so there is nothing to probe.
xml_adapter = [[:leptris, "leptris"], [:nokogiri, "nokogiri"], [:rexml, nil]].find do |adapter, library|
  (library.nil? || loadable.call(library)) && accepted.call(adapter)
end

unless xml_adapter
  # Nothing was accepted: let lutaml-model's own error surface.
  Lutaml::Model::Config.configure { |config| config.xml_adapter_type = :rexml }
end

# Moxml's own default adapter (used by Moxml.new directly, e.g. the TTX
# exporter) resolves independently of lutaml-model's config. Point it at
# the adapter chosen above so both XML lanes agree — on Ruby 4.1 moxml's
# leptris default crashes without the native layer.
begin
  require "moxml"
  if Moxml::Config.respond_to?(:default_adapter=)
    Moxml::Config.default_adapter = (xml_adapter && xml_adapter.first) || :rexml
  end
rescue LoadError
  nil
end

module Fontisan
  #
  # Each namespace under Fontisan has a hub file at lib/fontisan/<ns>.rb
  # that declares autoloads for its children. This file autoloads those
  # hubs plus the flat Fontisan::* classes. Files are loaded lazily on
  # first reference.

  # Core
  require "fontisan/version"
  autoload :Constants, "fontisan/constants"
  autoload :LoadingModes, "fontisan/loading_modes"
  autoload :ConversionOptions, "fontisan/conversion_options"
  autoload :Context, "fontisan/context"

  # Errors (all defined in fontisan/error)
  autoload :Error, "fontisan/error"
  autoload :InvalidFontError, "fontisan/error"
  autoload :UnsupportedFormatError, "fontisan/error"
  autoload :CorruptedTableError, "fontisan/error"
  autoload :MissingTableError, "fontisan/error"
  autoload :ParseError, "fontisan/error"
  autoload :SubsettingError, "fontisan/error"
  autoload :HintLossError, "fontisan/error"
  autoload :VariationError, "fontisan/error"
  autoload :InvalidCoordinatesError, "fontisan/error"
  autoload :MissingVariationTableError, "fontisan/error"
  autoload :InvalidAxisError, "fontisan/error"
  autoload :RegionOverlapError, "fontisan/error"
  autoload :DeltaMismatchError, "fontisan/error"
  autoload :InvalidInstanceIndexError, "fontisan/error"
  autoload :CorruptedVariationDataError, "fontisan/error"
  autoload :InvalidVariationDataError, "fontisan/error"
  autoload :VariationDataCorruptedError, "fontisan/error"
  autoload :VariationConversionError, "fontisan/error"
  autoload :UnsupportedVariationConversionError, "fontisan/error"
  autoload :MultipleCbdtSourcesError, "fontisan/error"
  autoload :GlyphLimitExceededError, "fontisan/error"
  autoload :PartitionCapExceededError, "fontisan/error"

  # Namespace hubs (each hub declares its own child autoloads)
  autoload :Binary, "fontisan/binary"
  autoload :Audit, "fontisan/audit"
  autoload :Collection, "fontisan/collection"
  autoload :Commands, "fontisan/commands"
  autoload :Converters, "fontisan/converters"
  autoload :Export, "fontisan/export"
  autoload :Formatters, "fontisan/formatters"
  autoload :Hints, "fontisan/hints"
  autoload :Models, "fontisan/models"
  autoload :Optimizers, "fontisan/optimizers"
  autoload :Parsers, "fontisan/parsers"
  autoload :Pipeline, "fontisan/pipeline"
  autoload :Subset, "fontisan/subset"
  autoload :Svg, "fontisan/svg"
  autoload :SvgToGlyf, "fontisan/svg_to_glyf"
  autoload :Tables, "fontisan/tables"
  autoload :Type1, "fontisan/type1"
  autoload :Ufo, "fontisan/ufo"
  autoload :Unicode, "fontisan/unicode"
  autoload :Utilities, "fontisan/utilities"
  autoload :Utils, "fontisan/utils"
  autoload :Validation, "fontisan/validation"
  autoload :Validators, "fontisan/validators"
  autoload :Variable, "fontisan/variable"
  autoload :Variation, "fontisan/variation"
  autoload :Woff2, "fontisan/woff2"

  # Flat classes (no inner namespace)
  autoload :BaseCollection, "fontisan/base_collection"
  autoload :Cli, "fontisan/cli"
  autoload :DfontCollection, "fontisan/dfont_collection"
  autoload :FontLoader, "fontisan/font_loader"
  autoload :FontWriter, "fontisan/font_writer"
  autoload :GlyphAccessor, "fontisan/glyph_accessor"
  autoload :MetricsCalculator, "fontisan/metrics_calculator"
  autoload :OpenTypeCollection, "fontisan/open_type_collection"
  autoload :OpenTypeFont, "fontisan/open_type_font"
  autoload :OpenTypeFontExtensions, "fontisan/open_type_font_extensions"
  autoload :OutlineExtractor, "fontisan/outline_extractor"
  autoload :SfntFont, "fontisan/sfnt_font"
  autoload :SfntSource, "fontisan/sfnt_source"
  autoload :SfntTable, "fontisan/sfnt_table"
  autoload :SfntBuilder, "fontisan/sfnt_builder"
  autoload :Reference, "fontisan/reference"
  autoload :Engine, "fontisan/engine"
  autoload :ByteOps, "fontisan/byte_ops"
  autoload :Native, "fontisan/native"
  autoload :Ffi, "fontisan/ffi"
  autoload :FfiPlatform, "fontisan/ffi_platform"
  autoload :Scan, "fontisan/scan"
  autoload :Stitcher, "fontisan/stitcher"
  autoload :StitcherCli, "fontisan/stitcher_cli"
  autoload :TrueTypeCollection, "fontisan/true_type_collection"
  autoload :TrueTypeFont, "fontisan/true_type_font"
  autoload :TrueTypeFontExtensions, "fontisan/true_type_font_extensions"
  autoload :Type1Font, "fontisan/type1_font"
  autoload :Woff2Collection, "fontisan/woff2_collection"
  autoload :Woff2Font, "fontisan/woff2_font"
  autoload :SfntDirectory, "fontisan/sfnt_directory"
  autoload :OutputGuard, "fontisan/output_guard"
  autoload :WoffContainer, "fontisan/woff_container"
  autoload :WoffFont, "fontisan/woff_font"

  # SFNT offset table and table directory (defined in sfnt_font.rb)
  autoload :OffsetTable, "fontisan/sfnt_font"
  autoload :TableDirectory, "fontisan/sfnt_font"

  # WOFF headers and table directory entries
  autoload :WoffHeader, "fontisan/woff_font"
  autoload :WoffTableDirectoryEntry, "fontisan/woff_font"
  autoload :Woff2TableDirectoryEntry, "fontisan/woff2_font"
  # Per-Ractor operating state. Public operations delegate to the active
  # Context; an explicit `context:` keyword selects another one without
  # mutating the caller's default.
  class << self
    # The default Context for this Ractor (shared by its fibers, isolated from
    # other Ractors).
    def default_context
      store = context_store
      store[:fontisan_default_context] ||= Context.new
    end

    # The active Context: the one bound by {with_context}, else this Ractor's
    # default.
    def context
      context_store[:fontisan_active_context] || default_context
    end

    # Run the block with +context+ as the active Context for this Ractor.
    # Passing nil uses the current default Context.
    def with_context(context)
      return yield if context.nil?

      store = context_store
      previous = store[:fontisan_active_context]
      store[:fontisan_active_context] = context
      yield
    ensure
      store[:fontisan_active_context] = previous if context
    end

    def logger
      context.logger
    end

    def logger=(log)
      context.logger = log
    end

    def configure
      yield context if block_given?
      context
    end

    def context_store
      RactorSupport.store
    end
  end

  # Get font information.
  #
  # Supports both full and brief modes. Brief mode uses metadata loading for
  # 5x faster parsing by loading only essential tables (name, head, hhea,
  # maxp, OS/2, post). Returns FontInfo with 13 essential fields in brief mode
  # or all 38 fields in full mode.
  #
  # @param path [String] Path to font file
  # @param brief [Boolean] Use brief mode for fast identification (default: false)
  # @param font_index [Integer] Index for TTC/OTC files (default: 0)
  # @return [Models::FontInfo, Models::CollectionInfo, Models::CollectionBriefInfo] Font information
  #
  # @example Get full info
  #   info = Fontisan.info("font.ttf")
  #   puts info.family_name
  #   puts info.copyright  # populated in full mode
  #
  # @example Get brief info (5x faster)
  #   info = Fontisan.info("font.ttf", brief: true)
  #   puts info.family_name       # populated
  #   puts info.postscript_name   # populated
  #   puts info.copyright         # nil (not populated in brief mode)
  #
  # @example Serialize to JSON
  #   info = Fontisan.info("font.ttf", brief: true)
  #   puts info.to_json
  def self.info(path, brief: false, font_index: 0, context: nil)
    with_context(context) do
      Commands::InfoCommand.new(path, brief: brief, font_index: font_index).run
    end
  end

  # Convert a font to a different format.
  #
  # Delegates to {Commands::ConvertCommand}. Format-specific compression knobs
  # are declared by each strategy (single source of truth) and forwarded
  # through the transformation pipeline.
  #
  # WOFF uses zlib and runs on every browser that supports web fonts (IE9+,
  # all evergreen browsers). WOFF2 uses Brotli for ~30% smaller output but
  # requires modern browsers — use WOFF when legacy support matters.
  #
  # @param path [String] Input font file
  # @param to [Symbol, String] Target format: :ttf, :otf, :type1, :woff,
  #   :woff2, :svg, :ttc, :otc, :dfont
  # @param output [String] Output font file path
  # @param opts [Hash] Conversion options. Format-specific knobs:
  #   - WOFF:  :zlib_level (0–9, default 6), :uncompressed (bool),
  #     :compression_threshold (bytes)
  #   - WOFF2: :brotli_quality (0–11, default 11), :transform_tables (bool)
  #   - Variable fonts: :coordinates, :instance_index, :preserve_variation
  #   - Collections: :target_format ("preserve"|"ttf"|"otf")
  # @return [Fontisan::Reference::ConvertResult] result with #success?,
  #   #output_path, source/target format, input/output sizes, and variation
  #   strategy.
  #
  # @example TTF → WOFF2 (modern browsers)
  #   Fontisan.convert("f.ttf", to: :woff2, output: "f.woff2", brotli_quality: 11)
  #
  # @example TTF → WOFF (legacy browsers, max zlib)
  #   Fontisan.convert("f.ttf", to: :woff, output: "f.woff", zlib_level: 9)
  #
  # @example WOFF with no compression (legal per WOFF 1.0 §5.1)
  #   Fontisan.convert("f.ttf", to: :woff, output: "f.woff", uncompressed: true)
  def self.convert(path, to:, output:, context: nil, **)
    # Through the Reference gate on every tier: the gate picks the tier, records
    # who served the call, and never prints (the Ruby tier used to print progress
    # here while the native tiers stayed silent).
    # TODO(2f): UnpackCommand and the Thor CLI still call their commands directly.
    with_context(context) do
      Reference.convert(path, to: to, output: output, **)
    end
  end

  # Scan font files into one row per font face, with the names, indexability
  # result and variable instances an indexer needs. Delegates to
  # {Reference.scan}; never raises for a bad font (the failure is in the row).
  #
  # @param paths [Array<String>] font file paths
  # @return [Array<Fontisan::Reference::ScanRow>] rows (see docs/reference-facade.md)
  def self.scan(paths, context: nil)
    with_context(context) do
      Reference.scan(paths)
    end
  end

  # Validate a font file using specified profile
  #
  # Runs the unified profile-driven validation (`Fontisan::Validation`;
  # docs/validation-unification.md): the named profile's requirements
  # (model requirements and audit checks) against the loaded font.
  #
  # @param path [String] Path to font file
  # @param profile [Symbol, String] Validation profile (default: :default)
  #   Profiles are the YAML profiles in `lib/fontisan/validation/profiles/`;
  #   the named entry points are:
  #   - :indexability - Fast validation for font discovery
  #   - :usability - Basic usability for installation
  #   - :production - Comprehensive quality checks
  #   - :web - Web embedding and optimization
  #   - :spec_compliance - Full OpenType spec compliance
  #   - :fontspector - The Fontspector universal checks
  #   - :strict - Strict OpenType specification compliance checks
  #   - :default - Basic model requirements + the default audit checks
  # @param options [Hash] Additional validation options
  # @return [Models::ValidationReport] Validation report with issues and status
  # @raise [ArgumentError] for an unknown profile
  #
  # @example Validate with default profile
  #   report = Fontisan.validate("font.ttf")
  #   puts "Valid: #{report.valid?}"
  #
  # @example Validate for web use
  #   report = Fontisan.validate("font.ttf", profile: :web)
  #   puts "Errors: #{report.summary.errors}"
  #
  # @example Validate and get detailed report
  #   report = Fontisan.validate("font.ttf", profile: :production)
  #   puts report.to_yaml
  def self.validate(path, profile: :default, options: {}, context: nil)
    with_context(context) do
      resolved = Validation::Runner.profile(profile)
      mode = (resolved.loading_mode || "full").to_sym
      font = FontLoader.load(path, mode: mode)
      Validation::Runner.report(font, profile: profile, font_path: path)
    end
  end
end
