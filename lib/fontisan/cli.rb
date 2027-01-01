# frozen_string_literal: true

require "thor"

module Fontisan
  # Command-line interface for Fontisan.
  #
  # This class provides the Thor-based CLI with commands for extracting
  # font information and listing tables. It supports multiple output formats
  # (text, YAML, JSON) and various options for controlling output behavior.
  #
  # @example Run the info command
  #   Fontisan::Cli.start(['info', 'font.ttf'])
  class Cli < Thor
    # A Thor::Error (unknown command, missing --output) must fail the process:
    # without this Thor exits 0 and prints a deprecation warning.
    def self.exit_on_failure?
      true
    end

    class_option :format, type: :string, default: "text",
                          desc: "Output format (text, yaml, json)",
                          aliases: "-f"
    class_option :font_index, type: :numeric, default: 0,
                              desc: "Font index for TTC files",
                              aliases: "-i"
    class_option :verbose, type: :boolean, default: false,
                           desc: "Enable verbose output",
                           aliases: "-v"
    class_option :quiet, type: :boolean, default: false,
                         desc: "Suppress non-error output",
                         aliases: "-q"

    desc "ufo", "UFO source operations (build, convert, validate)"
    subcommand "ufo", Fontisan::Ufo::Cli

    desc "stitch", "Stitch glyphs from multiple source fonts into one output"
    subcommand "stitch", StitcherCli

    desc "audit FONT_FILE", "Produce a structured audit report (identity, style, coverage, layout)"
    option :output, type: :string,
                    desc: "Output file path. For collections, use a directory path."
    option :no_codepoints, type: :boolean, default: false,
                           desc: "Omit the codepoint list from the report"
    option :font_index, type: :numeric, default: nil,
                        desc: "Audit only the given face of a collection"
    option :validate, type: :string, default: nil,
                      desc: "Run validation checks. Use 'true' for all, or a " \
                            "profile name: default, structural, ots, layout, " \
                            "variable, hinting, web, spec, per_table, strict"
    option :list_profiles, type: :boolean, default: false,
                           desc: "List available validation profiles and exit"
    option :fail_on_error, type: :boolean, default: true,
                           desc: "Exit with code 1 if validation finds errors " \
                                 "(only applies with --validate)"
    # Produce a structured font audit report (YAML or JSON).
    def audit(font_file = nil)
      return list_audit_profiles if options[:list_profiles]

      raise Thor::Error, "FONT_FILE is required" if font_file.nil?

      cmd_options = options.dup
      cmd_options[:include_codepoints] = !options[:no_codepoints]
      cmd_options[:validate] = parse_validate_option(options[:validate])
      command = Commands::AuditCommand.new(font_file, cmd_options)
      result = command.run
      write_audit_result(result, options[:output])
      exit_on_validation_errors(result) if options[:validate] && options[:fail_on_error]
    rescue Errno::ENOENT
      warn "File not found: #{font_file}" unless options[:quiet]
      exit 1
    end

    desc "info PATH", "Display font information"
    option :brief, type: :boolean, default: false,
                   desc: "Brief mode - only essential info (5x faster, uses metadata loading)",
                   aliases: "-b"
    # Extract and display comprehensive font metadata.
    #
    # @param path [String] Path to the font file or collection
    def info(path)
      command = Commands::InfoCommand.new(path, options)
      info = command.run
      output_result(info) unless options[:quiet]
    rescue Errno::ENOENT
      if options[:verbose]
        raise
      else
        warn "File not found: #{path}" unless options[:quiet]
        exit 1
      end
    end

    desc "ls FILE", "List contents (fonts in collection or font summary)"
    # List contents of font files with auto-detection.
    #
    # For collections (TTC/OTC): Lists all fonts in the collection
    # For individual fonts (TTF/OTF): Shows quick font summary
    #
    # @param file [String] Path to the font or collection file
    #
    # @example List fonts in collection
    #   fontisan ls fonts.ttc
    #
    # @example Show font summary
    #   fontisan ls font.ttf
    def ls(file)
      command = Commands::LsCommand.new(file, options)
      result = command.run
      output_result(result)
    rescue Errno::ENOENT, Error => e
      handle_error(e)
    end

    desc "tables FONT_FILE", "List OpenType tables"
    # List all OpenType tables in the font file.
    #
    # @param font_file [String] Path to the font file
    def tables(font_file)
      command = Commands::TablesCommand.new(font_file, options)
      result = command.run
      output_result(result)
    rescue Errno::ENOENT, Error => e
      handle_error(e)
    end

    desc "glyphs FONT_FILE", "List glyph names"
    # List glyph names from the font file.
    #
    # @param font_file [String] Path to the font file
    def glyphs(font_file)
      command = Commands::GlyphsCommand.new(font_file, options)
      result = command.run
      output_result(result)
    rescue Errno::ENOENT, Error => e
      handle_error(e)
    end

    desc "unicode FONT_FILE", "List Unicode to glyph mappings"
    # List Unicode to glyph index mappings from the font file.
    #
    # @param font_file [String] Path to the font file
    def unicode(font_file)
      command = Commands::UnicodeCommand.new(font_file, options)
      result = command.run
      output_result(result)
    rescue Errno::ENOENT, Error => e
      handle_error(e)
    end

    desc "variable FONT_FILE", "Display variable font information"
    # Display variable font variation axes and instances.
    #
    # @param font_file [String] Path to the font file
    def variable(font_file)
      command = Commands::VariableCommand.new(font_file, options)
      result = command.run
      output_result(result)
    rescue Errno::ENOENT, Error => e
      handle_error(e)
    end

    desc "optical-size FONT_FILE", "Display optical size information"
    # Display optical size information from the font file.
    #
    # @param font_file [String] Path to the font file
    def optical_size(font_file)
      command = Commands::OpticalSizeCommand.new(font_file, options)
      result = command.run
      output_result(result)
    rescue Errno::ENOENT, Error => e
      handle_error(e)
    end

    desc "scripts FONT_FILE", "List supported scripts from GSUB/GPOS tables"
    # List all scripts supported by the font from GSUB and GPOS tables.
    #
    # @param font_file [String] Path to the font file
    def scripts(font_file)
      command = Commands::ScriptsCommand.new(font_file, options)
      result = command.run
      output_result(result)
    rescue Errno::ENOENT, Error => e
      handle_error(e)
    end

    desc "features FONT_FILE", "List GSUB/GPOS features"
    option :script, type: :string,
                    desc: "Script tag to query (e.g., latn, cyrl, arab). If not specified, shows features for all scripts",
                    aliases: "-s"
    # List OpenType features available for scripts.
    # If no script is specified, shows features for all scripts.
    #
    # @param font_file [String] Path to the font file
    def features(font_file)
      command = Commands::FeaturesCommand.new(font_file, options)
      result = command.run
      output_result(result)
    rescue Errno::ENOENT, Error => e
      handle_error(e)
    end

    desc "subset FONT_FILE", "Subset a font to specific glyphs"
    option :text, type: :string,
                  desc: "Text to subset (e.g., 'Hello World')",
                  aliases: "-t"
    option :glyphs, type: :string,
                    desc: "Comma-separated glyph IDs (e.g., '0,1,65,66,67')",
                    aliases: "-g"
    option :unicode, type: :string,
                     desc: "Comma-separated Unicode codepoints (e.g., 'U+0041,U+0042' or '0x41,0x42')",
                     aliases: "-u"
    option :output, type: :string, required: true,
                    desc: "Output file path",
                    aliases: "-o"
    option :profile, type: :string, default: "pdf",
                     desc: "Subsetting profile (pdf, web, minimal)",
                     aliases: "-p"
    option :retain_gids, type: :boolean, default: false,
                         desc: "Retain original glyph IDs (leave gaps)"
    option :drop_hints, type: :boolean, default: false,
                        desc: "Drop hinting instructions"
    option :drop_names, type: :boolean, default: false,
                        desc: "Drop glyph names from post table"
    option :unicode_ranges, type: :boolean, default: true,
                            desc: "Prune OS/2 Unicode ranges"
    option :axes, type: :string,
                  desc: "Variation axes to retain, comma-separated (e.g., 'wght,wdth')"
    # Subset a font to specific glyphs.
    #
    # You must specify one of --text, --glyphs, or --unicode to define
    # which glyphs to include in the subset.
    #
    # @param font_file [String] Path to the font file
    def subset(font_file)
      command = Commands::SubsetCommand.new(font_file, options)
      result = command.run_routed

      unless options[:quiet]
        puts "Subset font created:"
        puts "  Input: #{result[:input]}"
        puts "  Output: #{result[:output]}"
        puts "  Original glyphs: #{result[:original_glyphs]}"
        puts "  Subset glyphs: #{result[:subset_glyphs]}"
        puts "  Profile: #{result[:profile]}"
        puts "  Size: #{format_size(result[:size])}"
      end
    rescue Errno::ENOENT, Error => e
      handle_error(e)
    end

    desc "convert FONT_FILE", "Convert font to different format"
    option :to, type: :array, required: true,
                desc: "Target format(s): ttf, otf, type1, t1, ttc, otc, dfont, svg, " \
                      "woff (zlib — works on all browsers incl. legacy), " \
                      "woff2 (Brotli — ~30% smaller, modern browsers only). " \
                      "Pass multiple times (--to woff --to woff2) or comma-separated " \
                      "(--to woff,woff2) for multi-format output.",
                aliases: "-t"
    option :output, type: :string,
                    desc: "Output file path (required unless --show-options)",
                    aliases: "-o"
    option :coordinates, type: :string,
                         desc: "Instance coordinates (e.g., wght=700,wdth=100)",
                         aliases: "-c"
    option :instance_index, type: :numeric,
                            desc: "Named instance index",
                            aliases: "-n"
    option :preserve_variation, type: :boolean,
                                desc: "Force variation preservation (auto-detected by default)"
    option :no_validate, type: :boolean, default: false,
                         desc: "Skip output validation"
    option :preserve_hints, type: :boolean, default: false,
                            desc: "Preserve rendering hints during conversion (TTF→OTF preservations may be limited)"
    option :target_format, type: :string, default: "preserve",
                           desc: "Target outline format for collections: preserve (default), ttf, or otf"
    option :wght, type: :numeric,
                  desc: "Weight axis value (alternative to --coordinates)"
    option :wdth, type: :numeric,
                  desc: "Width axis value (alternative to --coordinates)"
    option :slnt, type: :numeric,
                  desc: "Slant axis value (alternative to --coordinates)"
    option :ital, type: :numeric,
                  desc: "Italic axis value (alternative to --coordinates)"
    option :opsz, type: :numeric,
                  desc: "Optical size axis value (alternative to --coordinates)"
    # Conversion options
    option :preset, type: :string,
                    desc: "Use named preset (type1_to_modern, modern_to_type1, web_optimized, archive_to_modern)"
    option :show_options, type: :boolean, default: false,
                          desc: "Show recommended options for the conversion and exit"
    option :decompose, type: :boolean,
                       desc: "Decompose composite glyphs (opening option)"
    option :convert_curves, type: :boolean,
                            desc: "Convert curves during conversion (opening option)"
    option :scale_to_1000, type: :boolean,
                           desc: "Scale to 1000 units per em (opening option)"
    option :autohint, type: :boolean,
                      desc: "Auto-hint the font (opening option)"
    option :generate_unicode, type: :boolean,
                              desc: "Generate Unicode mappings (Type 1 opening option)"
    option :hinting_mode, type: :string,
                          desc: "Hinting mode: preserve, auto, none, or full"
    option :hint_loss, type: :string,
                       desc: "Hint loss policy for outline conversion: error, warn (default), or ignore"
    option :optimize_cff, type: :boolean,
                          desc: "Enable CFF subroutine optimization"
    option :optimize_tables, type: :boolean,
                             desc: "Enable table optimization"
    option :decompose_on_output, type: :boolean,
                                 desc: "Decompose on output (generating option)"
    # Compression knobs — declared by each strategy (single source of truth:
    # Converters::* strategies). Cross-format misuse is caught at convert time
    # by FormatConverter.validate_options_for_target! with a clear ArgumentError.
    option :zlib_level, type: :numeric,
                        desc: "WOFF only: zlib compression level (0–9, default 6)"
    option :uncompressed, type: :boolean,
                          desc: "WOFF only: store tables uncompressed (legal per WOFF 1.0 §5.1)"
    option :compression_threshold, type: :numeric,
                                   desc: "WOFF only: skip compression for tables smaller than N bytes (default 100)"
    option :brotli_quality, type: :numeric,
                            desc: "WOFF2 only: Brotli quality (0–11, default 11)"
    option :transform_tables, type: :boolean,
                              desc: "WOFF2 only: apply glyf/loca and hmtx transformations"
    # Convert a font to a different format using the universal transformation pipeline.
    #
    # Supported conversions:
    # - TTF ↔ OTF: Outline format conversion
    # - Type 1 ↔ TTF/OTF: Adobe Type 1 font conversion
    # - WOFF/WOFF2: Web font packaging
    # - Variable fonts: Automatic variation preservation or instance generation
    # - Collections (TTC/OTC/dfont): Preserve mixed TTF+OTF by default, or standardize with --target-format
    #
    # Web fonts — WOFF vs WOFF2:
    # WOFF uses zlib compression and works on every browser that supports
    # web fonts at all (IE9+, all evergreen browsers). WOFF2 uses Brotli and
    # is ~30% smaller but requires modern browsers (Chrome 36+, Firefox 39+,
    # Safari 12+, Edge 14+). Old browsers cannot decode Brotli, so for legacy
    # support serve WOFF. Tune knobs with --zlib-level / --brotli-quality /
    # --uncompressed (WOFF only) / --transform-tables (WOFF2 only).
    #
    # Collection Format Support:
    # TTC, OTC, and dfont all support mixed TrueType and OpenType fonts. By default, original font formats
    # are preserved during collection conversion (--target-format preserve). Use --target-format ttf to
    # convert all fonts to TrueType, or --target-format otf to convert all to OpenType/CFF.
    #
    # Variable Font Operations:
    # The pipeline automatically detects whether variation data can be preserved based on
    # source and target formats. For same outline family (TTF→WOFF or OTF→WOFF2), variation
    # is preserved automatically. For cross-family conversions (TTF↔OTF), an instance is
    # generated unless --preserve-variation is explicitly set.
    #
    # Instance Generation:
    # Use --coordinates to specify exact axis values (e.g., wght=700,wdth=100) or
    # --instance-index to use a named instance. Individual axis options (--wght, --wdth)
    # are also supported for convenience.
    #
    # @param font_file [String] Path to the font file
    #
    # @example Convert TTF to OTF
    #   fontisan convert font.ttf --to otf --output font.otf
    #
    # @example Convert Type 1 to OTF
    #   fontisan convert font.pfb --to otf --output font.otf
    #
    # @example Convert OTF to Type 1
    #   fontisan convert font.otf --to type1 --output font.pfb
    #
    # @example Convert TTC to OTC (preserves mixed formats by default)
    #   fontisan convert family.ttc --to otc --output family.otc
    #
    # @example Convert TTC to OTC with all fonts as TrueType
    #   fontisan convert family.ttc --to otc --output family.otc --target-format ttf
    #
    # @example Convert TTC to OTC with all fonts as OpenType/CFF
    #   fontisan convert family.ttc --to otc --output family.otc --target-format otf
    #
    # @example Generate bold instance at specific coordinates
    #   fontisan convert variable.ttf --to ttf --output bold.ttf --coordinates "wght=700,wdth=100"
    #
    # @example Generate bold instance using individual axis options
    #   fontisan convert variable.ttf --to ttf --output bold.ttf --wght 700
    #
    # @example Use named instance
    #   fontisan convert variable.ttf --to woff2 --output bold.woff2 --instance-index 0
    #
    # @example Force variation preservation (if compatible)
    #   fontisan convert variable.ttf --to woff2 --output variable.woff2 --preserve-variation
    #
    # @example Convert without validation
    #   fontisan convert font.ttf --to otf --output font.otf --no-validate
    #
    # @example Use named preset
    #   fontisan convert font.pfb --to otf --output font.otf --preset type1_to_modern
    #
    # @example Show recommended options for conversion
    #   fontisan convert font.ttf --to otf --show-options
    #
    # @example Convert with custom options
    #   fontisan convert font.ttf --to otf --output font.otf --autohint --hinting-mode auto
    def convert(font_file)
      # Detect source format from file
      source_format = detect_source_format(font_file)

      # Handle --show-options
      if options[:show_options]
        show_recommended_options(source_format,
                                 options[:to].is_a?(Array) ? options[:to].first : options[:to])
        return
      end

      # Validate output is provided when not using --show-options
      unless options[:output]
        raise Thor::Error, "Output path is required. Use --output option."
      end

      # Build ConversionOptions
      conv_options = build_conversion_options(source_format,
                                              Array(options[:to]).first,
                                              options)

      # Build instance coordinates from axis options
      instance_coords = build_instance_coordinates(options)

      # Merge coordinates and ConversionOptions into convert_options
      convert_options = options.to_h.dup
      if instance_coords.any?
        convert_options[:instance_coordinates] = instance_coords
      end

      # Add ConversionOptions if built
      convert_options[:options] = conv_options if conv_options

      command = Commands::ConvertCommand.new(font_file, convert_options)
      command.run_routed
    rescue Errno::ENOENT, Error => e
      handle_error(e)
    end

    desc "instance FONT_FILE",
         "Generate static font instance from variable font"
    option :output, type: :string,
                    desc: "Output file path",
                    aliases: "-o"
    option :wght, type: :numeric,
                  desc: "Weight axis value"
    option :wdth, type: :numeric,
                  desc: "Width axis value"
    option :slnt, type: :numeric,
                  desc: "Slant axis value"
    option :ital, type: :numeric,
                  desc: "Italic axis value"
    option :opsz, type: :numeric,
                  desc: "Optical size axis value"
    option :named_instance, type: :string,
                            desc: "Use named instance by fvar index (e.g., 0, 1; see --list-instances)",
                            aliases: "-n"
    option :list_instances, type: :boolean, default: false,
                            desc: "List available named instances",
                            aliases: "-l"
    option :to, type: :string,
                desc: "Convert to format (ttf, otf, woff, woff2, svg)",
                aliases: "-t"
    # Generate static font instance from variable font.
    #
    # You can specify axis coordinates using --wght, --wdth, etc., or use
    # a predefined named instance with --named-instance. Use --list-instances
    # to see available named instances.
    #
    # @param font_file [String] Path to the variable font file
    #
    # @example Generate bold instance
    #   fontisan instance variable.ttf --wght=700 --output=bold.ttf
    #
    # @example Use named instance
    #   fontisan instance variable.ttf --named-instance=0 --output=bold.ttf
    #
    # @example Instance with format conversion
    #   fontisan instance variable.ttf --wght=700 --to=woff2 --output=bold.woff2
    #
    # @example List available instances
    #   fontisan instance variable.ttf --list-instances
    def instance(font_file)
      command = Commands::InstanceCommand.new
      command.execute(font_file, options)
    rescue Errno::ENOENT, Error => e
      handle_error(e)
    end

    desc "dump-table FONT_FILE TABLE_TAG", "Dump raw table data to stdout"
    # Dump raw binary table data to stdout.
    #
    # @param font_file [String] Path to the font file
    # @param table_tag [String] Four-character table tag (e.g., 'name', 'head')
    def dump_table(font_file, table_tag)
      command = Commands::DumpTableCommand.new(font_file, table_tag, options)
      raw_data = command.run

      # Write binary data directly to stdout
      $stdout.binmode
      $stdout.write(raw_data)
    rescue Errno::ENOENT, Error => e
      handle_error(e)
    end

    desc "validate [FONT_FILE]", "Validate font file"
    long_desc <<-DESC
      Validate font file against quality checks and standards.

      Supports individual fonts (TTF/OTF) and font collections (TTC/OTC/dfont).
      For collections, validates each font and provides a summary report.

      Validation is profile-driven: profiles are YAML data under
      lib/fontisan/validation/profiles/ (21 profiles; run --list for all).

      Profiles (-p/--profile):
        default          - Basic model requirements + the 21 default audit checks (default)
        indexability     - Fast indexing validation (metadata only, 10 requirements)
        usability        - Installation compatibility (34 requirements)
        production       - Comprehensive quality (42 requirements)
        web              - Web font readiness (web-font requirements + OTS/WOFF2 checks)
        spec_compliance  - OpenType spec compliance (42 requirements)
        fontspector      - Fontspector parity checks (229 checks: 153 implemented, 76 context-skipped)
        strict           - Strict OpenType specification compliance independent of reference quirks

      Collection validation with profiles:
        When validating TTC/OTC/dfont collections, the selected profile
        determines which tables are loaded and which checks are performed
        for each font in the collection. Use 'indexability' for quick
        validation or 'production' for comprehensive quality checks.

      Return values (with -R/--return-value-results):
        0  No results
        1  Execution errors
        2  Fatal errors found
        3  Errors found
        4  Warnings found
        5  Info issues found
    DESC

    option :exclude, aliases: "-e", type: :array, desc: "Tests to exclude"
    option :list, aliases: "-l", type: :boolean, desc: "List available profiles"
    option :output, aliases: "-o", type: :string, desc: "Output file"
    option :full_report, aliases: "-r", type: :boolean, desc: "Full report"
    option :return_value_results, aliases: "-R", type: :boolean,
                                  desc: "Use return value for results"
    option :summary_report, aliases: "-S", type: :boolean,
                            desc: "Summary report"
    option :profile, aliases: "-p", type: :string, default: "default",
                     desc: "Validation profile"
    option :table_report, aliases: "-T", type: :boolean, desc: "Tabular report"
    option :verbose, aliases: "-v", type: :boolean, desc: "Verbose output"
    option :suppress_warnings, aliases: "-W", type: :boolean,
                               desc: "Suppress warnings"

    def validate(*font_files)
      if options[:list]
        list_available_tests
        return
      end

      # Validate argument count
      if font_files.empty?
        raise(Thor::Error, "FONT_FILE is required unless using --list")
      elsif font_files.size > 1
        raise(Thor::Error,
              "Too many arguments. validate accepts only one font file.\n" \
              "To validate multiple files, run validate separately for each.\n" \
              "To validate all fonts in a collection, use: fontisan validate collection.ttc")
      end

      font_file = font_files.first

      cmd = Commands::ValidateCommand.new(
        input: font_file,
        profile: options[:profile],
        exclude: options[:exclude] || [],
        output: options[:output],
        format: options[:format].to_sym,
        full_report: options[:full_report],
        summary_report: options[:summary_report],
        table_report: options[:table_report],
        verbose: options[:verbose],
        suppress_warnings: options[:suppress_warnings],
        return_value_results: options[:return_value_results],
      )

      exit cmd.run
    rescue Thor::Error => e
      unless options[:quiet]
        warn "ERROR: #{e.message}"
        warn
        help("validate")
      end
      exit 1
    rescue StandardError => e
      error "Validation failed: #{e.message}"
      exit 1
    end

    desc "export FONT_FILE", "Export font to TTX/YAML/JSON format"
    option :output, type: :string,
                    desc: "Output file path (default: stdout)",
                    aliases: "-o"
    option :format, type: :string, default: "yaml",
                    desc: "Export format (yaml, json, ttx)",
                    aliases: "-f"
    option :tables, type: :array,
                    desc: "Specific tables to export",
                    aliases: "-t"
    option :binary_format, type: :string, default: "hex",
                           desc: "Binary encoding (hex, base64)",
                           aliases: "-b"

    def export(font_file)
      command = Commands::ExportCommand.new(
        input: font_file,
        output: options[:output],
        format: options[:format].to_sym,
        tables: options[:tables],
        binary_format: options[:binary_format].to_sym,
      )
      exit command.run
    end

    desc "validate-collection PATH",
         "Validate a TTC/OTC/dfont (face count, glyph cap, cmap union)"
    option :expected_faces, type: :numeric,
                            desc: "Required face count"
    option :max_glyphs, type: :numeric, default: Fontisan::Commands::ValidateCollectionCommand::DEFAULT_MAX_GLYPHS,
                        desc: "Per-face glyph cap"
    option :expected_cmap_union, type: :numeric,
                                 desc: "Minimum cmap union size across all faces"
    def validate_collection(path)
      cmd = Commands::ValidateCollectionCommand.new(
        input: path,
        expected_faces: options[:expected_faces],
        max_glyphs: options[:max_glyphs],
        expected_cmap_union: options[:expected_cmap_union],
      )
      exit cmd.run
    rescue ArgumentError => e
      warn "ERROR: #{e.message}"
      exit 1
    end

    desc "version", "Display version information"
    # Display the Fontisan version.
    def version
      puts "Fontisan version #{Fontisan::VERSION}"
    end

    desc "unpack FONT_FILE", "Unpack fonts from TTC/OTC collection"
    option :output_dir, type: :string, required: true,
                        desc: "Output directory for extracted fonts",
                        aliases: "-d"
    option :font_index, type: :numeric,
                        desc: "Extract specific font by index (default: extract all)",
                        aliases: "-i"
    option :format, type: :string,
                    desc: "Output format (ttf, otf, woff, woff2)",
                    aliases: "-f"
    option :prefix, type: :string,
                    desc: "Filename prefix for extracted fonts",
                    aliases: "-p"
    # Extract individual fonts from a TTC (TrueType Collection) or OTC (OpenType Collection) file.
    #
    # This command unpacks fonts from collection files, optionally converting them
    # to different formats during extraction.
    #
    # @param font_file [String] Path to the TTC/OTC collection file
    #
    # @example Extract all fonts to directory
    #   fontisan unpack family.ttc --output-dir extracted/
    #
    # @example Extract specific font by index
    #   fontisan unpack family.ttc --output-dir extracted/ --font-index 0
    #
    # @example Extract with format conversion
    #   fontisan unpack family.ttc --output-dir extracted/ --format woff2
    #
    # @example Extract with custom prefix
    #   fontisan unpack family.ttc --output-dir extracted/ --prefix "NotoSans"
    def unpack(font_file)
      command = Commands::UnpackCommand.new(font_file, options)
      result = command.run_routed

      unless options[:quiet]
        puts "Collection unpacked successfully:"
        puts "  Input: #{result[:collection]}"
        puts "  Output directory: #{result[:output_dir]}"
        puts "  Fonts extracted: #{result[:fonts_extracted]}/#{result[:num_fonts]}"
        result[:extracted_files].each do |file|
          size = File.size(file)
          puts "  - #{File.basename(file)} (#{format_size(size)})"
        end
      end
    rescue Errno::ENOENT, Error => e
      handle_error(e)
    end

    desc "pack FONT_FILES...", "Pack multiple fonts into TTC/OTC collection"
    option :output, type: :string, required: true,
                    desc: "Output collection file path",
                    aliases: "-o"
    option :format, type: :string, default: "ttc",
                    desc: "Collection format (ttc, otc, dfont)",
                    aliases: "-f"
    option :optimize, type: :boolean, default: true,
                      desc: "Enable table sharing optimization",
                      aliases: "--optimize"
    option :analyze, type: :boolean, default: false,
                     desc: "Show analysis report before building",
                     aliases: "--analyze"
    # Create a TTC (TrueType Collection), OTC (OpenType Collection), or dfont (Apple Data Fork Font) from multiple font files.
    #
    # This command combines multiple fonts into a single collection file with
    # shared table deduplication to save space. It supports TTC, OTC, and dfont formats.
    #
    # @param font_files [Array<String>] Paths to input font files (minimum 2 required)
    #
    # @example Pack fonts into TTC
    #   fontisan pack font1.ttf font2.ttf font3.ttf --output family.ttc
    #
    # @example Pack into OTC with analysis
    #   fontisan pack Regular.otf Bold.otf Italic.otf --output family.otc --analyze
    #
    # @example Pack into dfont (Apple suitcase)
    #   fontisan pack font1.ttf font2.otf --output family.dfont --format dfont
    #
    # @example Pack without optimization
    #   fontisan pack font1.ttf font2.ttf --output collection.ttc --no-optimize
    def pack(*font_files)
      command = Commands::PackCommand.new(font_files, options)
      result = command.run

      unless options[:quiet]
        puts "Collection created successfully:"
        puts "  Output: #{result[:output_path] || result[:output]}"
        puts "  Format: #{result[:format].upcase}"
        puts "  Fonts: #{result[:num_fonts]}"
        puts "  Size: #{format_size(result[:output_size] || result[:total_size])}"
        if result[:space_savings]&.positive?
          puts "  Space saved: #{format_size(result[:space_savings])}"
          puts "  Sharing: #{result[:statistics][:sharing_percentage]}%"
        end
      end
    rescue Errno::ENOENT, Error => e
      handle_error(e)
    end

    private

    # Build instance coordinates from CLI axis options
    #
    # @param options [Hash] CLI options
    # @return [Hash] Coordinates hash
    def build_instance_coordinates(options)
      coords = {}
      coords["wght"] = options[:wght].to_f if options[:wght]
      coords["wdth"] = options[:wdth].to_f if options[:wdth]
      coords["slnt"] = options[:slnt].to_f if options[:slnt]
      coords["ital"] = options[:ital].to_f if options[:ital]
      coords["opsz"] = options[:opsz].to_f if options[:opsz]
      coords
    end

    # Output the result in the requested format.
    #
    # @param result [Object] The result object to output
    def output_result(result)
      output = case options[:format]
               when "yaml"
                 result.to_yaml
               when "json"
                 result.to_json
               else
                 format_as_text(result)
               end

      puts output unless options[:quiet]
    end

    # Write the audit result to stdout or a file. For a single report,
    # the output path (if given) is the file path. For a collection,
    # the output path is a directory; each face is written as
    # `{font_index:02d}-{postscript_name}.yaml`.
    def write_audit_result(result, output_path)
      if result.is_a?(Array)
        write_audit_collection(result, output_path)
      else
        write_audit_single(result, output_path)
      end
    end

    def write_audit_single(report, output_path)
      content = serialize_audit(report)
      if output_path
        FileUtils.mkpath(File.dirname(output_path)) unless File.dirname(output_path) == "."
        File.write(output_path, content)
      else
        puts content unless options[:quiet]
      end
    end

    def write_audit_collection(reports, output_path)
      if output_path
        FileUtils.mkpath(output_path)
        reports.each do |report|
          name = audit_face_filename(report)
          File.write(File.join(output_path, name), serialize_audit(report))
        end
        say("Wrote #{reports.size} reports to #{output_path}") unless options[:quiet]
      else
        puts serialize_audit(reports) unless options[:quiet]
      end
    end

    def serialize_audit(report)
      case options[:format]
      when "json" then report.to_json
      when "text", nil then format_audit_as_text(report)
      else report.to_yaml
      end
    end

    # Format an AuditReport as human-readable text for terminal use.
    # Groups fields into sections: provenance, identity, style,
    # coverage, layout, validation summary.
    def format_audit_as_text(report)
      lines = []
      lines << "=== Font Audit Report ==="
      lines.concat(format_audit_provenance(report))
      lines.concat(format_audit_identity(report))
      lines.concat(format_audit_style(report))
      lines.concat(format_audit_coverage(report))
      lines.concat(format_audit_layout(report))
      lines.concat(format_audit_validation(report))
      lines.join("\n")
    end

    def format_audit_provenance(report)
      lines = []
      lines << "  Source: #{report.source_file}"
      lines << "  Format: #{report.source_format}"
      lines << "  SHA256: #{report.source_sha256[0, 16]}..." if report.source_sha256
      lines << "  Fontisan: #{report.fontisan_version}" if report.fontisan_version
      lines << ""
    end

    def format_audit_identity(report)
      lines = ["Identity:"]
      lines << "  Family: #{report.family_name}"
      lines << "  Subfamily: #{report.subfamily_name}"
      lines << "  Full: #{report.full_name}"
      lines << "  PostScript: #{report.postscript_name}"
      lines << "  Version: #{report.version}"
      lines << ""
    end

    def format_audit_style(report)
      lines = ["Style:"]
      lines << "  Weight: #{report.weight_class}"
      lines << "  Width: #{report.width_class}"
      lines << "  Italic: #{report.italic}"
      lines << "  Bold: #{report.bold}"
      lines << "  Variable: #{report.is_variable}"
      report.axes&.each do |axis|
        lines << "    #{axis.tag}: #{axis.min_value}–#{axis.max_value} " \
                 "(default #{axis.default_value})"
      end
      lines << ""
    end

    def format_audit_coverage(report)
      lines = ["Coverage:"]
      lines << "  Glyphs: #{report.total_glyphs}"
      lines << "  Codepoints: #{report.total_codepoints}"
      lines << "  cmap subtables: #{report.cmap_subtables&.join(', ')}" if report.cmap_subtables&.any?
      lines << ""
    end

    def format_audit_layout(report)
      scripts = report.opentype_scripts
      features = report.features
      return [] unless scripts&.any? || features&.any?

      lines = ["Layout:"]
      lines << "  Scripts: #{scripts&.join(', ')}" if scripts&.any?
      lines << "  Features: #{features&.join(', ')}" if features&.any?
      lines << ""
    end

    def format_audit_validation(report)
      summary = report.validation_summary
      return [] unless summary

      lines = ["Validation:"]
      lines << "  Errors: #{summary.error_count}"
      lines << "  Warnings: #{summary.warning_count}"
      lines << "  Info: #{summary.info_count}"
      result = summary.passed ? "PASSED" : "FAILED"
      lines << "  Result: #{result}"
      lines << ""
      report.validation_issues&.each do |issue|
        lines << "    [#{issue.severity.upcase}] #{issue.category}: #{issue.message}"
      end
      lines
    end

    def audit_face_filename(report)
      safe_name = report.postscript_name&.gsub(%r{[^A-Za-z0-9._-]}, "_") || "font"
      suffix = options[:format] == "json" ? "json" : "yaml"
      idx = report.font_index || 0
      format("%<idx>02d-%<name>s.%<suffix>s", idx: idx, name: safe_name, suffix: suffix)
    end

    # The --validate option is either nil (no validation), "true" (run all
    # checks), or a profile name (e.g. "ots", "structural").
    def parse_validate_option(raw)
      return nil if raw.nil? || raw.empty?
      return true if raw == "true"

      raw.to_sym
    end

    # Print available validation profiles with their requirement counts.
    def list_audit_profiles
      puts "Available validation profiles for --validate:"
      puts ""
      Validation::Runner.profile_names.each do |name|
        count = Validation::Runner.profile(name).requirements.size
        puts "  #{name.to_s.ljust(15)} #{count} requirements"
      end
      puts ""
      puts "Usage: fontisan audit font.ttf --validate <profile>"
      puts "       fontisan audit font.ttf --validate true  (default profile)"
    end

    # Exit with code 1 if the audit found error-level issues.
    # For collections, aggregates across all faces.
    def exit_on_validation_errors(result)
      issues = if result.is_a?(Array)
                 result.flat_map(&:validation_issues)
               else
                 result.validation_issues || []
               end
      has_errors = issues.any? { |i| %w[error fatal].include?(i.severity) }
      return unless has_errors

      error_count = issues.count { |i| %w[error fatal].include?(i.severity) }
      warn "Audit found #{error_count} error(s) — exiting with code 1"
      exit 1
    end

    def serialize_report(report, format)
      format == :json ? report.to_json : report.to_yaml
    end

    # Format result as human-readable text.
    #
    # @param result [Object] The result object to format
    # @return [String] Formatted text output
    def format_as_text(result)
      formatter = Formatters::TextFormatter.new
      formatter.format(result)
    end

    # Format file size in human-readable form
    #
    # @param size [Integer] Size in bytes
    # @return [String] Formatted size
    def format_size(size)
      if size < 1024
        "#{size} bytes"
      elsif size < 1024 * 1024
        "#{(size / 1024.0).round(2)} KB"
      else
        "#{(size / (1024.0 * 1024)).round(2)} MB"
      end
    end

    # Handle errors based on verbosity settings.
    #
    # @param error [Error, Errno::ENOENT] The error to handle
    def handle_error(error)
      raise error if options[:verbose]

      # Convert Errno::ENOENT to user-friendly message
      if error.is_a?(Errno::ENOENT)
      end
      message = error.message

      warn message unless options[:quiet]
      exit 1
    end

    # List available validation tests/profiles
    #
    # @return [void]
    def list_available_tests
      puts "Available validation profiles:"
      Validation::Runner.profile_names.each do |name|
        puts "  #{name.to_s.ljust(20)} - #{Validation::Runner.profile(name).description}"
      end
    end

    # Detect source format from file extension
    #
    # @param font_file [String] Path to the font file
    # @return [Symbol] Detected format symbol
    def detect_source_format(font_file)
      ext = File.extname(font_file).downcase
      case ext
      when ".ttf"
        :ttf
      when ".otf"
        :otf
      when ".pfb", ".pfa"
        :type1
      when ".ttc"
        :ttc
      when ".otc"
        :otc
      when ".dfont"
        :dfont
      when ".woff"
        :woff
      when ".woff2"
        :woff2
      when ".svg"
        :svg
      else
        # Default to TTF for unknown extensions
        :ttf
      end
    end

    # Show recommended options for a conversion
    #
    # @param source_format [Symbol] Source format
    # @param target_format_str [String] Target format string
    # @return [void]
    def show_recommended_options(source_format, target_format_str)
      target_format = Fontisan::ConversionOptions.normalize_format(target_format_str)

      puts "\nRecommended options for #{source_format.to_s.upcase} → #{target_format.to_s.upcase} conversion:"
      puts "=" * 70

      # Show recommended options
      recommended = Fontisan::ConversionOptions.recommended(from: source_format,
                                                            to: target_format)
      puts "\nOpening options:"
      if recommended.opening.any?
        recommended.opening.each do |key, value|
          puts "  --#{key.to_s.gsub('_', '-')}: #{value}"
        end
      else
        puts "  (none)"
      end

      puts "\nGenerating options:"
      if recommended.generating.any?
        recommended.generating.each do |key, value|
          puts "  --#{key.to_s.gsub('_', '-')}: #{value}"
        end
      else
        puts "  (none)"
      end

      puts "\nAvailable presets:"
      Fontisan::ConversionOptions.available_presets.each do |preset|
        puts "  #{preset}"
      end

      puts "\nTo use preset:"
      puts "  fontisan convert #{source_format} --to #{target_format} --preset <name> --output output.ext"
      puts "\n"
    end

    # Build ConversionOptions from CLI options
    #
    # @param source_format [Symbol] Source format
    # @param target_format_str [String] Target format string
    # @param opts [Hash] CLI options
    # @return [ConversionOptions, nil] Built ConversionOptions or nil
    def build_conversion_options(source_format, target_format_str, opts)
      target_format = Fontisan::ConversionOptions.normalize_format(target_format_str)

      # Use preset if specified
      if opts[:preset]
        return Fontisan::ConversionOptions.from_preset(opts[:preset])
      end

      # Build opening options from CLI flags
      opening = {}
      opening[:decompose_composites] = true if opts[:decompose]
      opening[:convert_curves] = true if opts[:convert_curves]
      opening[:scale_to_1000] = true if opts[:scale_to_1000]
      opening[:autohint] = true if opts[:autohint]
      opening[:generate_unicode] = true if opts[:generate_unicode]

      # Build generating options from CLI flags
      generating = {}
      generating[:hinting_mode] = opts[:hinting_mode] if opts[:hinting_mode]
      generating[:hint_loss] = opts[:hint_loss] if opts[:hint_loss]
      generating[:decompose_on_output] = true if opts[:decompose_on_output]
      generating[:optimize_tables] = true if opts[:optimize_tables]

      # Only create ConversionOptions if any options were set
      return nil if opening.empty? && generating.empty?

      Fontisan::ConversionOptions.new(
        from: source_format,
        to: target_format,
        opening: opening,
        generating: generating,
      )
    end
  end
end
