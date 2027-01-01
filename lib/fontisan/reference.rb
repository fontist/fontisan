# frozen_string_literal: true

require "digest"
require "json"

module Fontisan
  # The reference facade: one path-based entry point per engine operation.
  #
  # Every golden is generated through this module and every engine tier
  # (Ruby, native, FFI) serves the same operations, so the signatures, return
  # schemas and error surfaces here are the contract. Operations take a file
  # path, never a loaded font object. They wrap existing classes and add no
  # behaviour except three deliberate additions:
  #
  # 1. An optional `timestamp:` (Unix seconds) reaches the places Ruby stamps
  #    `head.modified` from the clock (WOFF2 encode, and StaticFontBuilder).
  #    nil keeps today's behaviour; operations that do not stamp ignore it.
  # 2. {.subset} copies fontist's `glyph_ids` step (cmap -> uniq -> sort and
  #    its "None of the requested characters exist in <name>" error) before
  #    calling `Subset::Builder` with the web profile.
  # 3. {.convert} runs `Fontisan.convert` quietly (ConvertCommand prints to
  #    stdout otherwise).
  #
  # Read-type results ({.read}, {.audit}, {.audit_dir}, {.scan}) are typed
  # value objects ({ReadFace}, {AuditReport}, {AuditDirRow}, {ScanRow}) over
  # plain JSON-ready data: Hash with String keys sorted bytewise, Array,
  # String, Integer, true, false, nil. They never contain a Float (Fixed 16.16
  # values are raw integers) or a clock value. See docs/reference-facade.md or
  # REFERENCE-FACADE.md at the repository root.
  #
  # Errors: operations let the wrapped class's exception propagate unchanged
  # (Errno::ENOENT, Fontisan::InvalidFontError, Fontisan::Error
  # "Conversion failed: ...", ArgumentError for bad options, ...). {.scan}
  # and {.audit_dir} never raise for a bad font; they record the failure in
  # the row.
  module Reference
    FONT_EXTENSIONS = %w[.ttf .otf .ttc .otc .woff .woff2 .dfont .pfa .pfb].freeze

    # Tables whose parsed header fields are included in {.read}.
    SNAPSHOT_TABLES = {
      "head" => :head, "hhea" => :hhea, "maxp" => :maxp, "OS/2" => :os2
    }.freeze

    FIXED_ONE = 65_536

    # Paint node + color stop budget for the COLR read section, the Rust
    # `paint_json` budget and the parser's node budget.
    COLR_READ_NODE_BUDGET = 65_536

    # The engine's `MAX_COVERAGE_RANGES`: the face-facts coverage range cap.
    # A face with more ranges keeps the first 8,192 and flags
    # `coverage.ranges_truncated`.
    MAX_COVERAGE_RANGES = 8_192

    VARIATION_DIGESTS = {
      "gvar" => :gvar, "HVAR" => :hvar, "VVAR" => :hvar, "MVAR" => :mvar, "STAT" => :stat
    }.freeze

    POST_FIELDS = %i[version_raw italic_angle_raw underline_position underline_thickness
                     is_fixed_pitch min_mem_type42 max_mem_type42 min_mem_type1
                     max_mem_type1].freeze

    METADATA_NAME_IDS = [1, 2, 4, 6, 16, 17, 21, 22].freeze

    # Ruby errors a malformed font can provoke inside the parsers and builders.
    # They are not part of any contract; {.malformed_font} turns them into
    # Fontisan::InvalidFontError. A bare RuntimeError is deliberately absent:
    # the loaders raise "Invalid <Type> file: ..." and the specs and goldens
    # pin that class. EOFError is absent too: the corpus goldens (read, audit,
    # scan of the truncated fonts) pin it as the reference behaviour.
    PARSER_LEAKS = [NoMethodError, IndexError, RangeError, TypeError, ZeroDivisionError].freeze

    autoload :TableDigests, "fontisan/reference/table_digests"

    # Typed results (see fontisan/reference/values.rb).
    %w[AuditAxis AuditDirRow AuditReport CmapDigest ConvertResult ErrorInfo
       FaceAxis FaceCoverage FaceFacts FaceFeatures FaceGroup FaceKind
       FaceLineMetrics FaceNames FaceTraits FaceVertical FvarAxis FvarData
       FvarInstance HmtxMetrics LayoutData LayoutTable MetadataFace NameRecord
       OutlineHashes OutlineSummary PostData ReadFace ScanErrors ScanIssue
       ScanNames ScanRow ScanValidation TableDigest TableInfo TableListFace
       ValidationIssue ValidationSummary Value VariationData
       VariableInstance].each do |name|
      autoload name.to_sym, "fontisan/reference/values"
    end

    class << self
      # The InvalidFontError text for a leaked parser error, shared with the
      # engine tiers that mirror the Ruby classes the engine reports.
      def malformed_message(klass, message)
        "Malformed font data (#{klass}): #{message}"
      end

      # Read the structure of every face in a font file.
      #
      # @param path [String]
      # @param mode [Symbol] :metadata or :full (FontLoader loading mode)
      # @param lazy [Boolean] FontLoader lazy flag
      # @return [Array<ReadFace>] one typed face per collection member
      def read(path, mode: :metadata, lazy: true)
        path = path_arg(path)
        malformed_font do
          sha = Digest::SHA256.file(path).hexdigest
          format = FontLoader.detect_format(path)&.to_s
          count = face_count(path)
          faces = Array.new(count) do |index|
            font = FontLoader.load(path, font_index: index, mode: mode, lazy: lazy)
            begin
              read_face(font, index, sha, format, mode, lazy)
            ensure
              font.close if font.respond_to?(:close)
            end
          end
          normalize(faces)
        end
      end

      # Lightweight metadata-only read for one face per font file.
      #
      # Unlike {.read}, this loads only the metadata tables and returns the
      # cataloging fields callers need (family/style names, weight/width
      # class, italic/bold flags, units per em and glyph count). It does not
      # compute file/table digests or build the full read snapshot.
      #
      # @param path [String]
      # @return [Array<MetadataFace>] one typed face per collection member
      def metadata(path)
        path = path_arg(path)
        malformed_font do
          fast = metadata_sfnt_face(path)
          next normalize([fast]) if fast

          format = FontLoader.detect_format(path)&.to_s
          count = face_count(path)
          faces = Array.new(count) do |index|
            font = FontLoader.load(path, font_index: index,
                                         mode: :metadata, lazy: true)
            begin
              metadata_face(font, index, format)
            ensure
              font.close if font.respond_to?(:close)
            end
          end
          normalize(faces)
        end
      end

      # Table directory of every face in a font file.
      #
      # Decodes only the table directory (tags and uncompressed lengths): no
      # table body is read and no digest is computed. For WOFF and WOFF2 this
      # is the lightweight decode/inspect path; for SFNT it is the offset
      # table's directory.
      #
      # @param path [String]
      # @return [Array<TableListFace>] one typed face per collection member
      def tables(path)
        path = path_arg(path)
        malformed_font do
          format = FontLoader.detect_format(path)&.to_s
          if format == "woff2"
            entries = Fontisan::Woff2Font.table_directory(path).map do |entry|
              { tag: table_tag(entry.tag), length: entry.orig_length.to_i }
            end
            next normalize([{ index: 0, format: format, tables: entries }])
          end

          count = face_count(path)
          faces = Array.new(count) do |index|
            font = FontLoader.load(path, font_index: index,
                                         mode: :metadata, lazy: true)
            begin
              table_list_face(font, index, format)
            ensure
              font.close if font.respond_to?(:close)
            end
          end
          normalize(faces)
        end
      end

      # Per-glyph outline hashes of one face (full mode).
      #
      # glyf fonts: SHA-256 of the glyph's byte range in `glyf`, located by
      # the parsed `loca`. CFF/CFF2 fonts: SHA-256 of the glyph's
      # CharString bytes from the CharStrings INDEX. Empty glyphs hash the
      # empty string.
      #
      # @return [OutlineHashes] `#kind` ("glyf"/"cff"/"cff2"/nil) and `#hashes`
      def outline_hashes(path, index: 0)
        path = path_arg(path)
        malformed_font do
          font = FontLoader.load(path, font_index: index, mode: :full,
                                       lazy: true)
          begin
            normalize(outline_data(font))
          ensure
            font.close if font.respond_to?(:close)
          end
        end
      end

      # Structured audit of every face, without clock or version fields.
      #
      # @param path [String]
      # @param validate [Boolean, Symbol] false (no checks), true (default
      #   profile) or a profile name
      # @return [Array<AuditReport>] one canonical report per face
      def audit(path, validate: false)
        path = path_arg(path)
        result = malformed_font do
          Commands::AuditCommand.new(
            path, validate: validate || false, include_codepoints: false
          ).run
        end
        normalize(Array(result).map { |report| audit_hash(report) })
      end

      # Audit every font file below a directory.
      #
      # @param dir [String]
      # @param validate [Boolean, Symbol] as for {.audit}
      # @return [Array<AuditDirRow>] one entry per file, sorted by relative path:
      #   `#path`, `#faces` or `#error`
      def audit_dir(dir, validate: false)
        dir = path_arg(dir)
        files = font_files(dir)
        entries = files.map do |file|
          rel = relative_row_path(dir, file)
          begin
            { path: rel, faces: audit(file, validate: validate) }
          rescue StandardError => e
            { path: rel, error: { class: e.class.name, message: e.message } }
          end
        end
        normalize(entries)
      end

      # The path of an audit_dir row relative to +dir+, with "/" separators. An
      # engine tier on Windows reports "D:/a/dir\\file.ttf" (the directory as
      # given, then a native separator), so both sides are normalised before the
      # prefix is removed; elsewhere a backslash is an ordinary file name byte.
      #
      # @param dir [String]
      # @param path [String] the row's path, below +dir+
      # @param alt_separator [String, nil] the platform's second separator
      # @return [String]
      def relative_row_path(dir, path, alt_separator: File::ALT_SEPARATOR)
        if alt_separator
          dir = dir.tr(alt_separator, "/")
          path = path.tr(alt_separator, "/")
        end
        dir = dir.delete_suffix("/") while dir.end_with?("/")
        prefix = "#{dir}/"
        return path unless path.start_with?(prefix)

        # A glob over "dir//" yields "dir//a.ttf": drop every separator.
        path.delete_prefix(prefix).sub(%r{\A/+}, "")
      end

      # One row per font face for every path (see {Fontisan::Scan}).
      #
      # @param paths [Array<String>]
      # @return [Array<ScanRow>] rows in input order; never raises for a bad font
      def scan(paths)
        paths = Array(paths).map { |p| path_arg(p, must_exist: false) }
        normalize(Scan.call(paths))
      end

      # Per-face font facts: names (WWS, localized aliases, legacy family
      # split), style traits, kind/PANOSE/menu group, line and vertical
      # metrics (em box, BASE, ICF), feature inventory with stylistic set
      # names, and character coverage.
      #
      # Metric values are font units rounded to the nearest integer (half away
      # from zero); canonical documents carry no floats.
      #
      # @param path [String]
      # @return [Array<FaceFacts>] one typed face per face in the file
      def facts(path)
        path = path_arg(path)
        malformed_font do
          format = FontLoader.detect_format(path)&.to_s
          count = face_count(path)
          faces = Array.new(count) do |index|
            font = FontLoader.load(path, font_index: index, mode: :full,
                                         lazy: true)
            begin
              facts_face(font, index, format)
            ensure
              font.close if font.respond_to?(:close)
            end
          end
          normalize(faces)
        end
      end

      # The TN 5902 PostScript name of a variable font's instance at +coords+,
      # or nil for a static face (the default point gets `name` ID 6).
      #
      # @param path [String]
      # @param coords [Hash{String=>Numeric}] axis tag => user value
      # @param index [Integer] face index within a collection
      # @return [String, nil]
      def instance_postscript_name(path, coords: {}, index: 0)
        path = path_arg(path)
        malformed_font do
          font = FontLoader.load(path, font_index: index, mode: :full,
                                       lazy: true)
          begin
            Fontisan::Face.instance_postscript_name(font, coords)
          ensure
            font.close if font.respond_to?(:close)
          end
        end
      end

      # Convert a font file to another format.
      #
      # @param path [String]
      # @param to [Symbol, String] target format (:ttf, :otf, :woff, :woff2,
      #   :ttc, ...); a single format
      # @param output [String] output path
      # @param timestamp [Integer, Time, nil] fixed head.modified for WOFF2
      #   output; ignored for other targets
      # @return [ConvertResult] the ConvertCommand result (`success?`,
      #   `input_path`, `output_path`, `source_format`, `target_format`,
      #   `input_size`, `output_size`, `variation_strategy` | `num_fonts`)
      # @raise [Fontisan::Error] "Conversion failed: ..."
      def convert(path, output:, timestamp: nil, **options)
        path = path_arg(path)
        target = options.fetch(:to)
        opts = { quiet: true, **options.except(:to) }
        opts[:timestamp] = unix_seconds(timestamp) if stamps?(target, timestamp)
        # The command itself, not Fontisan.convert: that one dispatches to the
        # native tier and would loop back through the gate.
        Commands::ConvertCommand.new(path, { to: target, output: output, **opts }).run
      end

      # Extract one member of a collection as a standalone font.
      #
      # @return [String] path of the extracted file (as UnpackCommand reports)
      def extract(path, index:, output_dir:)
        path = path_arg(path)
        Commands::UnpackCommand.new(
          path, output_dir: output_dir, font_index: index
        ).run[:extracted_files].first
      end

      # Static instance of a variable font.
      #
      # @param coords [Hash{String=>Numeric}] axis tag => value
      # @param timestamp [Integer, Time, nil] accepted for uniformity;
      #   Instancer does not stamp, so it is ignored
      # @return [String] binary font bytes
      def instance(path, coords:, timestamp: nil)
        _ = timestamp
        path = path_arg(path)
        check_sfnt_directory(path)
        font = malformed_font { FontLoader.load(path, mode: :full, lazy: false) }
        values = coords.to_h { |tag, value| [tag.to_s, Float(value)] }
        malformed_font { Variable::Instancer.new(font).instance(values) }
      end

      # Glyph ids kept by a subset request (fontist's `glyph_ids`).
      #
      # @param unicodes [Array<Integer>, nil] codepoints
      # @param text [String, nil] characters to keep
      # @return [Array<Integer>] sorted, unique glyph ids
      # @raise [Fontisan::Error] "None of the requested characters exist in
      #   <basename>"
      def glyph_ids(path, unicodes: nil, text: nil)
        path = path_arg(path)
        font = malformed_font { FontLoader.load(path, mode: :full, lazy: false) }
        codepoints = Array(unicodes).map(&:to_i) + text.to_s.codepoints
        malformed_font { gids_for(font, codepoints, File.basename(path)) }
      end

      # Subset a font to the glyphs of the given characters.
      #
      # @param profile [String] subset profile (default "web")
      # @param timestamp [Integer, Time, nil] ignored: Subset::Builder keeps
      #   the source head.modified
      # @param layout_subset [Boolean] use the layout-aware web subsetter
      # @param axes [Array<String>, nil] variation axis tags to retain
      # @return [String] binary font bytes
      def subset(path, unicodes: nil, text: nil, profile: "web",
                 timestamp: nil, layout_subset: true, axes: nil)
        _ = timestamp
        path = path_arg(path)
        font = malformed_font { FontLoader.load(path, mode: :full, lazy: false) }
        codepoints = Array(unicodes).map(&:to_i) + text.to_s.codepoints
        options = Subset::Options.new(
          profile: profile,
          layout_subset: layout_subset,
          axes: Array(axes).map(&:to_s),
        )
        malformed_font do
          gids = gids_for(font, codepoints, File.basename(path))
          Subset::Builder.new(font, gids, options).build
        end
      end

      # Canonical JSON text of a read-type result: sorted keys, two-space
      # indent, trailing newline.
      def canonical_json(data)
        "#{JSON.pretty_generate(normalize(data))}\n"
      end

      # Recursively convert to JSON-ready data with sorted String keys.
      # Floats are rejected: Fixed values must be stored as raw integers.
      def normalize(value)
        case value
        when Hash
          value.map { |k, v| [k.to_s, normalize(v)] }.sort_by(&:first).to_h
        when Array then value.map { |v| normalize(v) }
        when Symbol then value.to_s
        when BinData::Base then normalize(value.snapshot)
        when Value then normalize(value.data)
        when Float
          raise ArgumentError, "Float #{value} in canonical output"
        else value
        end
      end

      # Wrap a raw engine result (canonical JSON-ready data) in its typed
      # value objects: {ReadFace}, {AuditReport}, {AuditDirRow}, {ScanRow},
      # {ConvertResult}, {OutlineHashes}.
      def wrap_result(operation, result)
        case operation
        when :read then Array(result).map { |face| ReadFace.new(face) }
        when :metadata then Array(result).map { |face| MetadataFace.new(face) }
        when :tables then Array(result).map { |face| TableListFace.new(face) }
        when :facts then Array(result).map { |face| FaceFacts.new(face) }
        when :instance_postscript_name then result
        when :audit then Array(result).map { |report| AuditReport.new(report) }
        when :audit_dir then Array(result).map { |row| AuditDirRow.new(row) }
        when :scan then Array(result).map { |row| ScanRow.new(row) }
        when :convert then ConvertResult.new(result)
        when :outline_hashes then OutlineHashes.new(result)
        else result
        end
      end

      private

      # Run a parse or build step of a font that may be malformed. A Ruby
      # internal error (see PARSER_LEAKS) becomes Fontisan::InvalidFontError, the
      # class every tier raises for bad font data; the original is the cause.
      def malformed_font
        yield
      rescue *PARSER_LEAKS => e
        raise InvalidFontError, malformed_message(e.class, e.message)
      end

      # A plain sfnt whose table directory runs past the end of the file fails
      # as convert does (the engine tiers' own check, fontist/fontisan#159),
      # not with whatever the loader or the instancer would trip over.
      def check_sfnt_directory(path)
        return unless File.file?(path) && %i[ttf otf].include?(FontLoader.detect_format(path))

        SfntDirectory.check!(File.binread(path))
      rescue SfntDirectory::Malformed => e
        raise Error, "Conversion failed: #{e.message}"
      end

      def path_arg(path, must_exist: true)
        unless path.is_a?(String) || path.respond_to?(:to_path)
          raise TypeError,
                "Reference operations take a file path, got #{path.class}"
        end

        path = File.path(path)
        raise Errno::ENOENT, path if must_exist && !File.exist?(path)

        path
      end

      def face_count(path)
        FontLoader.collection?(path) ? FontLoader.load_collection(path).num_fonts : 1
      end

      def font_files(dir)
        Dir.glob(File.join(dir, "**", "*"))
          .select { |f| File.file?(f) && FONT_EXTENSIONS.include?(File.extname(f).downcase) }
          .sort
      end

      def stamps?(target, timestamp)
        !timestamp.nil? && target.to_s == "woff2"
      end

      def unix_seconds(timestamp)
        timestamp.respond_to?(:to_time) ? timestamp.to_time.to_i : Integer(timestamp)
      end

      def gids_for(font, codepoints, name)
        cmap = font.table("cmap") or
          raise Fontisan::MissingTableError,
                "Required table 'cmap' not found in font"
        mappings = cmap.unicode_mappings
        gids = codepoints.uniq.filter_map { |cp| mappings[cp] }.uniq.sort
        return gids if gids.any?

        raise Fontisan::Error, "None of the requested characters exist in #{name}"
      end

      # ---- audit ---------------------------------------------------------

      def audit_hash(report)
        data = JSON.parse(report.to_json)
        data.delete("generated_at")
        data.delete("fontisan_version")
        data["font_revision_raw"] = fixed_raw(data.delete("font_revision"))
        data["axes"] = Array(data["axes"]).map { |axis| axis_raw(axis) }
        mask_addresses(data)
      end

      # Messages of checks that crash embed `#<Class:0x000...>`; the address
      # differs per run, so it is dropped: `#<Class>`.
      def mask_addresses(value)
        case value
        when String then value.gsub(/#<([\w:]+):0x\h+>/, '#<\\1>')
        when Array then value.map { |v| mask_addresses(v) }
        when Hash then value.transform_values { |v| mask_addresses(v) }
        else value
        end
      end

      def axis_raw(axis)
        %w[min_value default_value max_value].each_with_object(axis) do |key, h|
          h["#{key}_raw"] = fixed_raw(h.delete(key))
        end
      end

      def fixed_raw(value)
        value.nil? ? nil : (value * FIXED_ONE).round
      end

      # ---- read ----------------------------------------------------------

      def table_list_face(font, index, format)
        { index: index, format: format, tables: table_entries(font) }
      end

      # ---- facts ---------------------------------------------------------

      def facts_face(font, index, format)
        names = Fontisan::Face.names(font)
        traits = Fontisan::Face.traits(font)
        kind = Fontisan::Face.kind(font)
        group = Fontisan::Face.group(font, names ? names.family : "")
        line = Fontisan::Face.line_metrics(font)
        em_box, em_source = Fontisan::Face.em_box_with_source(font)
        features = Fontisan::Face.features(font)
        fvar = Fontisan::Face.table(font, "fvar")
        {
          index: index,
          format: format,
          names: names && face_names_data(names),
          traits: { weight: traits.weight, italic: traits.italic },
          kind: { format: kind.format, class: kind.class, panose: kind.panose },
          group: { group: group.group, native: group.native },
          line_metrics: line && face_line_data(line),
          vertical: {
            em_box: em_box.map { |v| canonical_units(v) },
            em_box_source: em_source,
            declared_em_box: Fontisan::Face.declared_em_box(font)&.map { |v| canonical_units(v) },
            ideographic_em_box: Fontisan::Face.ideographic_em_box(font)&.map { |v| canonical_units(v) },
            icf_box: Fontisan::Face.icf_box(font).map { |v| canonical_units(v) },
          },
          features: {
            tags: features.tags,
            stylistic_sets: features.stylistic_sets.to_h { |k, v| [k.to_s, v] },
          },
          variable: !fvar.nil?,
          axes: fvar ? face_axes_data(fvar) : [],
          named_instance_count: fvar ? fvar.instances.length : 0,
          coverage: face_coverage_data(font),
        }
      end

      # Character coverage: mapped codepoint count and inclusive ranges. The
      # engine caps the range list at MAX_COVERAGE_RANGES and flags truncation.
      def face_coverage_data(font)
        ranges = Fontisan::Face.coverage_ranges(font)
        data = {
          codepoints: Fontisan::Face.codepoint_count(font),
          ranges: ranges.first(MAX_COVERAGE_RANGES),
        }
        data[:ranges_truncated] = true if ranges.length > MAX_COVERAGE_RANGES
        data
      end

      def face_axes_data(fvar)
        fvar.axes.map do |axis|
          {
            tag: axis.axis_tag.to_s,
            min_raw: axis.min_value_raw.to_i,
            default_raw: axis.default_value_raw.to_i,
            max_raw: axis.max_value_raw.to_i,
            name_id: axis.axis_name_id.to_i,
          }
        end
      end

      def face_names_data(names)
        {
          family: names.family,
          style: names.style,
          legacy_family: names.legacy_family,
          legacy_style: names.legacy_style,
          legacy_family_split: names.legacy_family_split,
          wws: names.wws,
          family_aliases: names.family_aliases,
          style_aliases: names.style_aliases,
          full_name: names.full_name,
          postscript_name: names.postscript_name,
        }
      end

      def face_line_data(line)
        {
          units_per_em: canonical_units(line.units_per_em),
          ascent: canonical_units(line.ascent),
          descent: canonical_units(line.descent),
          leading: canonical_units(line.leading),
          typo_ascent: canonical_units(line.typo_ascent),
          cap_height: canonical_units(line.cap_height),
          x_height: canonical_units(line.x_height),
        }
      end

      # Font units in canonical documents are integers, rounded half away
      # from zero when a metric is fractional (e.g. a cap-height centred em
      # box).
      def canonical_units(value)
        value&.round
      end

      def table_entries(font)
        entries = case font
                  when Fontisan::Woff2Font, Fontisan::WoffFont
                    font.table_entries.map do |entry|
                      [entry.tag, entry.orig_length]
                    end
                  when Fontisan::SfntFont
                    font.tables.map do |entry|
                      [entry.tag, entry.table_length]
                    end
                  else
                    font.table_names.map { |tag| [tag, nil] }
                  end
        entries.map do |tag, length|
          { tag: table_tag(tag), length: length&.to_i }
        end
      end

      def table_tag(tag)
        tag.to_s.dup.force_encoding("UTF-8")
      end

      def metadata_sfnt_face(path)
        data = File.binread(path)
        format = sfnt_metadata_format(data)
        return nil unless format

        wanted = sfnt_metadata_tables(data)
        return nil unless wanted

        names = metadata_direct_names(wanted["name"])
        weight, width, selection = metadata_direct_os2(wanted["OS/2"])
        units = metadata_u16(wanted["head"], 18)
        mac_style = metadata_u16(wanted["head"], 44)
        glyph_count = metadata_u16(wanted["maxp"], 4)

        {
          index: 0,
          format: format,
          family_name: names[1],
          subfamily_name: names[2],
          full_name: names[4],
          postscript_name: names[6],
          typographic_family_name: names[16],
          typographic_subfamily_name: names[17],
          wws_family_name: names[21],
          wws_subfamily_name: names[22],
          weight_class: weight,
          width_class: width,
          italic: metadata_flag(selection, 0x1, mac_style, 0x2),
          bold: metadata_flag(selection, 0x20, mac_style, 0x1),
          units_per_em: units,
          glyph_count: glyph_count,
        }
      rescue StandardError
        nil
      end

      def sfnt_metadata_format(data)
        return nil if data.bytesize < 12

        case data.byteslice(0, 4)
        when "\x00\x01\x00\x00".b then "ttf"
        when "OTTO".b then "otf"
        end
      end

      def sfnt_metadata_tables(data)
        count = data.byteslice(4, 2).unpack1("n")
        return nil if 12 + (count * 16) > data.bytesize

        wanted = { "name" => nil, "OS/2" => nil, "head" => nil, "maxp" => nil }
        count.times do |index|
          entry = data.byteslice(12 + (index * 16), 16)
          tag = entry.byteslice(0, 4).force_encoding("UTF-8")
          next unless wanted.key?(tag)

          offset, length = entry.byteslice(8, 8).unpack("NN")
          return nil if offset + length > data.bytesize

          wanted[tag] = data.byteslice(offset, length)
        end
        wanted
      end

      def metadata_direct_names(bytes)
        return {} unless bytes && bytes.bytesize >= 6

        _format, count, storage_offset = bytes.byteslice(0, 6).unpack("nnn")
        return {} if storage_offset > bytes.bytesize

        storage = bytes.byteslice(storage_offset..) || "".b
        candidates = {}
        count.times do |index|
          record = bytes.byteslice(6 + (index * 12), 12)
          break unless record && record.bytesize == 12

          platform, _encoding, language, name_id, length, offset =
            record.unpack("nnnnnn")
          next unless METADATA_NAME_IDS.include?(name_id)

          priority = if platform == 3 && language == 0x409
                       :windows
                     elsif platform == 1 && language.zero?
                       :mac
                     end
          next unless priority

          key = [name_id, priority]
          next if candidates.key?(key)

          raw = if offset + length <= storage.bytesize
                  storage.byteslice(offset, length)
                end
          candidates[key] = decode_metadata_name(raw, platform, length)
        end
        METADATA_NAME_IDS.to_h do |id|
          [id, candidates[[id, :windows]] || candidates[[id, :mac]]]
        end
      end

      def decode_metadata_name(raw, platform, length)
        return nil unless raw && length.positive?

        case platform
        when 3, 0
          raw.dup.force_encoding("UTF-16BE")
            .encode("UTF-8", invalid: :replace, undef: :replace)
        when 1
          raw.dup.force_encoding("ASCII-8BIT")
            .encode("UTF-8", invalid: :replace, undef: :replace)
        else
          raw.dup.force_encoding("UTF-8").scrub
        end
      end

      def metadata_direct_os2(bytes)
        return [nil, nil, nil] unless bytes && bytes.bytesize >= 64

        weight, width = bytes.byteslice(4, 4).unpack("nn")
        [weight, width, bytes.byteslice(62, 2).unpack1("n")]
      end

      def metadata_u16(bytes, offset)
        return nil unless bytes && bytes.bytesize >= offset + 2

        bytes.byteslice(offset, 2).unpack1("n")
      end

      def metadata_face(font, index, format)
        metadata_face_values(
          available_table(font, "name"),
          available_table(font, "OS/2"),
          available_table(font, "head"),
          available_table(font, "maxp"),
          index, format
        )
      end

      def metadata_face_values(name, os2, head, maxp, index, format)
        selection = os2&.fs_selection
        mac_style = head&.mac_style

        {
          index: index,
          format: format,
          family_name: metadata_name(name, 1),
          subfamily_name: metadata_name(name, 2),
          full_name: metadata_name(name, 4),
          postscript_name: metadata_name(name, 6),
          typographic_family_name: metadata_name(name, 16),
          typographic_subfamily_name: metadata_name(name, 17),
          wws_family_name: metadata_name(name, 21),
          wws_subfamily_name: metadata_name(name, 22),
          weight_class: os2&.us_weight_class,
          width_class: os2&.us_width_class,
          italic: metadata_flag(selection, 0x1, mac_style, 0x2),
          bold: metadata_flag(selection, 0x20, mac_style, 0x1),
          units_per_em: head&.units_per_em,
          glyph_count: maxp&.num_glyphs,
        }
      end

      def metadata_name(table, name_id)
        return nil unless table

        table.english_name(name_id)
      rescue StandardError
        nil
      end

      def metadata_flag(selection, selection_bit, mac_style, mac_bit)
        flags = selection || mac_style
        return nil if flags.nil?

        bit = selection ? selection_bit : mac_bit
        (flags.to_i & bit) != 0
      end

      def read_face(font, index, sha, format, mode, lazy)
        face = {
          index: index,
          format: format,
          mode: mode.to_s,
          lazy: lazy ? true : false,
          file_sha256: sha,
          tables: table_digests(font),
          names: name_records(font),
          header_fields: header_fields(font),
          cmap: cmap_digest(font),
          fvar: fvar_data(font),
          outlines: outline_summary(font),
          hmtx_metrics: hmtx_metrics(font),
          post: post_data(font),
          layout: layout_data(font),
          variation: variation_data(font),
        }
        colr = colr_data(font)
        face[:colr] = colr unless colr.nil?
        face
      end

      # Digest of the per-glyph horizontal metrics as Tables::Hmtx#metric_for
      # decodes them (advance and lsb of every glyph). Raw-byte digests
      # (`tables`) cannot see a decoder bug and no convert golden reads hmtx,
      # so this is the only golden that does. (Parsed glyf coordinates are
      # covered by the convert goldens, which rebuild outlines in ttf -> otf.)
      # nil when hmtx is absent or gated out by the loading mode; `{error:
      # class}` when parsing fails.
      def hmtx_metrics(font)
        return nil unless available_table(font, "hmtx") && available_table(font, "hhea") && available_table(font, "maxp")

        hmtx = font.table("hmtx")
        hhea = font.table("hhea")
        num_glyphs = font.table("maxp").num_glyphs
        hmtx.parse_with_context(hhea.number_of_h_metrics, num_glyphs) unless hmtx.parsed?
        packed = Array.new(num_glyphs) do |gid|
          metric = hmtx.metric_for(gid)
          [metric[:advance_width], metric[:lsb]].pack("Nl>")
        end
        { count: num_glyphs, sha256: Digest::SHA256.hexdigest(packed.join) }
      rescue StandardError => e
        { error: e.class.name }
      end

      # post header fields plus a count and digest of the glyph names (names
      # joined with "\n"); a failure to read the names is recorded, not raised.
      def post_data(font)
        table = available_table(font, "post")
        return nil unless table

        data = POST_FIELDS.to_h { |f| [f, table.public_send(f).to_i] }
        begin
          names = table.glyph_names
          data[:glyph_name_count] = names.size
          data[:glyph_names_sha256] = Digest::SHA256.hexdigest(names.join("\n"))
        rescue StandardError => e
          data[:glyph_names_error] = e.class.name
        end
        data
      end

      # GSUB/GPOS script tags and, per script, feature tags, as the table
      # classes report them (they swallow parse errors and answer []).
      def layout_data(font)
        %w[GSUB GPOS].to_h do |tag|
          table = available_table(font, tag)
          next [tag, nil] unless table

          scripts = table.scripts
          by_script = table.script_features
          [tag, {
            scripts: scripts,
            features: scripts.to_h { |s| [s, by_script.fetch(s, [])] },
          }]
        end
      end

      # COLR table inspection: version, color glyph IDs, v0 records, resolved
      # v1 paint graphs and clip boxes, plus the variation-offset flags.
      # nil when the font has no COLR table or the loading mode gates it out;
      # {error: class} when the table cannot be parsed.
      def colr_data(font)
        table = available_table(font, "COLR")
        return nil unless table

        budget = [COLR_READ_NODE_BUDGET]
        {
          version: table.version,
          num_color_glyphs: table.num_color_glyphs,
          color_glyph_ids: table.color_glyph_ids,
          base_glyph_records: table.base_glyph_records.map do |record|
            {
              glyph_id: record.glyph_id,
              first_layer_index: record.first_layer_index,
              num_layers: record.num_layers,
            }
          end,
          layer_records: table.layer_records.map do |record|
            { glyph_id: record.glyph_id,
              palette_index: record.palette_index }
          end,
          base_glyph_paint_records: table.base_glyph_paint_records.map do |record|
            {
              glyph_id: record.glyph_id,
              paint: paint_data(table.paint_for_glyph(record.glyph_id),
                                budget),
            }
          end,
          clip_list: clip_list_data(table.clip_list),
          has_var_index_map: table.has_var_index_map?,
          has_item_variation_store: table.has_item_variation_store?,
        }
      rescue StandardError => e
        { error: e.class.name }
      end

      # One resolved COLR v1 paint node, with raw integer fields (the same
      # shape the Rust engine emits for the colr read section). Each node and
      # color stop charges the shared budget; an exhausted budget raises the
      # parse error class like the Rust parser's node budget.
      def paint_data(paint, budget)
        return nil unless paint

        budget[0] -= 1
        raise CorruptedTableError, "COLR paint graph exceeds node budget" if budget[0].negative?

        data = case paint
               when Tables::Colr::PaintColrLayers
                 {
                   format: paint.format,
                   num_layers: paint.num_layers,
                   first_layer_index: paint.first_layer_index,
                   layers: paint.layers.map { |layer| paint_data(layer, budget) },
                 }
               when Tables::Colr::PaintSolid
                 {
                   format: paint.format,
                   palette_index: paint.palette_index,
                   alpha_raw: paint.alpha_raw,
                 }
               when Tables::Colr::PaintLinearGradient
                 {
                   format: paint.format,
                   color_line: color_line_data(paint.color_line, budget),
                   x0: paint.x0, y0: paint.y0, x1: paint.x1,
                   y1: paint.y1, x2: paint.x2, y2: paint.y2
                 }
               when Tables::Colr::PaintRadialGradient
                 {
                   format: paint.format,
                   color_line: color_line_data(paint.color_line, budget),
                   x0: paint.x0, y0: paint.y0, radius0: paint.radius0,
                   x1: paint.x1, y1: paint.y1, radius1: paint.radius1
                 }
               when Tables::Colr::PaintSweepGradient
                 {
                   format: paint.format,
                   color_line: color_line_data(paint.color_line, budget),
                   center_x: paint.center_x, center_y: paint.center_y,
                   start_angle_raw: paint.start_angle_raw,
                   end_angle_raw: paint.end_angle_raw
                 }
               when Tables::Colr::PaintGlyph
                 { format: paint.format, glyph_id: paint.glyph_id,
                   paint: paint_data(paint.paint, budget) }
               when Tables::Colr::PaintColrGlyph
                 { format: paint.format, glyph_id: paint.glyph_id,
                   paint: paint_data(paint.paint, budget) }
               when Tables::Colr::PaintTransform
                 { format: paint.format, paint: paint_data(paint.paint, budget),
                   transform: affine_data(paint.transform) }
               when Tables::Colr::PaintTranslate
                 { format: paint.format, paint: paint_data(paint.paint, budget),
                   dx: paint.dx, dy: paint.dy }
               when Tables::Colr::PaintScale
                 { format: paint.format, paint: paint_data(paint.paint, budget),
                   scale_x_raw: paint.scale_x_raw,
                   scale_y_raw: paint.scale_y_raw }
               when Tables::Colr::PaintScaleAroundCenter
                 { format: paint.format, paint: paint_data(paint.paint, budget),
                   scale_x_raw: paint.scale_x_raw,
                   scale_y_raw: paint.scale_y_raw,
                   center_x: paint.center_x, center_y: paint.center_y }
               when Tables::Colr::PaintScaleUniform
                 { format: paint.format, paint: paint_data(paint.paint, budget),
                   scale_raw: paint.scale_raw }
               when Tables::Colr::PaintScaleUniformAroundCenter
                 { format: paint.format, paint: paint_data(paint.paint, budget),
                   scale_raw: paint.scale_raw,
                   center_x: paint.center_x, center_y: paint.center_y }
               when Tables::Colr::PaintRotate
                 { format: paint.format, paint: paint_data(paint.paint, budget),
                   angle_raw: paint.angle_raw }
               when Tables::Colr::PaintRotateAroundCenter
                 { format: paint.format, paint: paint_data(paint.paint, budget),
                   angle_raw: paint.angle_raw,
                   center_x: paint.center_x, center_y: paint.center_y }
               when Tables::Colr::PaintSkew
                 { format: paint.format, paint: paint_data(paint.paint, budget),
                   x_skew_angle_raw: paint.x_skew_angle_raw,
                   y_skew_angle_raw: paint.y_skew_angle_raw }
               when Tables::Colr::PaintSkewAroundCenter
                 { format: paint.format, paint: paint_data(paint.paint, budget),
                   x_skew_angle_raw: paint.x_skew_angle_raw,
                   y_skew_angle_raw: paint.y_skew_angle_raw,
                   center_x: paint.center_x, center_y: paint.center_y }
               when Tables::Colr::PaintComposite
                 { format: paint.format,
                   source: paint_data(paint.source_paint, budget),
                   composite_mode: paint.composite_mode,
                   backdrop: paint_data(paint.backdrop_paint, budget) }
               end
        if data && paint.variable? && !data.key?(:var_index_base) &&
            !data.key?(:transform)
          data[:var_index_base] = paint.var_index_base
        end
        data
      end

      def color_line_data(line, budget)
        budget[0] -= line.stops.length
        raise CorruptedTableError, "COLR paint graph exceeds node budget" if budget[0].negative?

        {
          extend_mode: line.extend_mode,
          stops: line.stops.map do |stop|
            data = {
              stop_offset_raw: stop.stop_offset_raw,
              palette_index: stop.palette_index,
              alpha_raw: stop.alpha_raw,
            }
            data[:var_index_base] = stop.var_index_base if stop.variable?
            data
          end,
        }
      end

      def affine_data(transform)
        data = {
          xx_raw: transform.xx_raw,
          yx_raw: transform.yx_raw,
          xy_raw: transform.xy_raw,
          yy_raw: transform.yy_raw,
          dx_raw: transform.dx_raw,
          dy_raw: transform.dy_raw,
        }
        data[:var_index_base] = transform.var_index_base if transform.variable?
        data
      end

      def clip_list_data(clip_list)
        return nil unless clip_list

        {
          format: clip_list.format,
          clips: clip_list.clips.map do |record|
            {
              start_glyph_id: record.start_glyph_id,
              end_glyph_id: record.end_glyph_id,
              clip_box: clip_box_data(record.clip_box),
            }
          end,
        }
      end

      def clip_box_data(box)
        return nil unless box

        data = {
          format: box.format,
          x_min: box.x_min, y_min: box.y_min,
          x_max: box.x_max, y_max: box.y_max
        }
        data[:var_index_base] = box.var_index_base if box.variable?
        data
      end

      # Parsed digests of the variation tables, from the raw table bytes
      # (see {TableDigests}). A table that cannot be read records the error.
      def variation_data(font)
        VARIATION_DIGESTS.to_h do |tag, digest|
          [tag, digest_table(font, tag, digest)]
        end
      end

      def digest_table(font, tag, digest)
        return nil unless font.has_table?(tag)

        font.table(tag)
        raw = raw_table(font, tag)
        raw ? TableDigests.public_send(digest, raw) : nil
      rescue ArgumentError
        nil
      rescue StandardError => e
        { error: e.class.name }
      end

      # Digest of every table the loading mode makes available. A table that
      # the mode gates out has a nil digest; a table that fails to load or
      # parse records the error class (Ruby fails lazily, on first access).
      def table_digests(font)
        font.table_names.map do |tag|
          entry = { tag: tag, length: nil, sha256: nil, error: nil }
          begin
            font.table(tag)
            raw = raw_table(font, tag)
            if raw
              entry[:length] = raw.bytesize
              entry[:sha256] = Digest::SHA256.hexdigest(raw)
            end
          rescue ArgumentError
            entry[:error] = nil # gated by the loading mode
          rescue StandardError => e
            entry[:error] = e.class.name
          end
          entry
        end
      end

      def raw_table(font, tag)
        if font.method(:table_data).arity.zero?
          font.table_data[tag]
        else
          font.table_data(tag)
        end
      end

      def name_records(font)
        table = available_table(font, "name")
        return [] unless table

        table.name_records.map do |record|
          {
            platform_id: record.platform_id.to_i,
            encoding_id: record.encoding_id.to_i,
            language_id: record.language_id.to_i,
            name_id: record.name_id.to_i,
            string: decode_name(table, record),
          }
        end
      end

      # Same decoding rules as fontist's decode_name_record_manually.
      def decode_name(table, record)
        storage = table.string_storage.to_s.b
        length = record.string_length
        return nil if record.string_offset + length > storage.bytesize || length.zero?

        data = storage.byteslice(record.string_offset, length)
        case record.platform_id.to_i
        when 0, 3
          data.dup.force_encoding("UTF-16BE")
            .encode("UTF-8", invalid: :replace, undef: :replace)
        when 1
          data.dup.force_encoding("ASCII-8BIT")
            .encode("UTF-8", invalid: :replace, undef: :replace)
        else
          data.dup.force_encoding("UTF-8").scrub
        end
      end

      def header_fields(font)
        SNAPSHOT_TABLES.keys.each_with_object({}) do |tag, out|
          table = available_table(font, tag)
          out[tag] = table ? snapshot(table) : nil
        end
      end

      def snapshot(table)
        table.snapshot.transform_values { |v| snapshot_value(v) }
      end

      # Strings that are printable ASCII (tags, vendor ids) stay text; any
      # other String is "0x" + hex.
      def snapshot_value(value)
        case value
        when String
          value.b.match?(/\A[\x20-\x7e]*\z/n) ? value : "0x#{value.b.unpack1('H*')}"
        when Array then value.map { |v| snapshot_value(v) }
        when Hash then value.transform_values { |v| snapshot_value(v) }
        else value
        end
      end

      # Count and digest of the sorted codepoints: SHA-256 over each
      # codepoint as a big-endian uint32, ascending.
      def cmap_digest(font)
        table = available_table(font, "cmap")
        return nil unless table

        codepoints = (table.unicode_mappings || {}).keys.sort
        {
          count: codepoints.size,
          sha256: Digest::SHA256.hexdigest(codepoints.pack("N*")),
          subtable_formats: table.subtable_formats,
        }
      end

      def fvar_data(font)
        table = available_table(font, "fvar")
        return nil unless table

        {
          axes: table.axes.map { |axis| snapshot(axis) },
          instances: table.instances.compact.map { |inst| instance_data(inst) },
        }
      end

      def instance_data(inst)
        {
          name_id: inst[:name_id],
          flags: inst[:flags],
          postscript_name_id: inst[:postscript_name_id],
          coordinates_raw: Array(inst[:coordinates]).map { |c| (c * FIXED_ONE).round },
        }
      end

      def outline_summary(font)
        data = outline_data(font)
        return { kind: nil, count: 0, digest: nil } if data[:kind].nil?

        hashes = data[:hashes]
        {
          kind: data[:kind],
          count: hashes.size,
          digest: Digest::SHA256.hexdigest(hashes.map { |h| [h].pack("H*") }.join),
        }
      rescue StandardError => e
        { kind: nil, count: 0, digest: nil, error: e.class.name }
      end

      def outline_data(font)
        if available_table(font, "glyf") && available_table(font, "loca")
          { kind: "glyf", hashes: glyf_hashes(font) }
        elsif (cff = cff_table(font))
          { kind: "cff", hashes: cff_hashes(cff) }
        elsif (cff2 = available_table(font, "CFF2"))
          raw = raw_table(font, "CFF2") || cff2.raw_data
          {
            kind: "cff2",
            hashes: TableDigests.cff2_charstrings(raw).map do |c|
              Digest::SHA256.hexdigest(c)
            end,
          }
        else
          { kind: nil, hashes: [] }
        end
      end

      def glyf_hashes(font)
        glyf = raw_table(font, "glyf")
        loca = font.table("loca")
        head = font.table("head")
        maxp = font.table("maxp")
        loca.parse_with_context(head.index_to_loc_format, maxp.num_glyphs) unless loca.parsed?
        Array.new(maxp.num_glyphs) do |gid|
          bytes = glyf.byteslice(loca.offset_for(gid), loca.size_of(gid)) || ""
          Digest::SHA256.hexdigest(bytes)
        end
      end

      # WoffFont#table returns nil for "CFF " (measured), so parse the raw
      # table when the font class gives no parsed one.
      def cff_table(font)
        parsed = available_table(font, "CFF ")
        return parsed if parsed

        raw = font.has_table?("CFF ") && raw_table(font, "CFF ")
        raw ? Tables::Cff.read(raw) : nil
      end

      def cff_hashes(cff)
        index = cff.charstrings_index
        return [] unless index

        Array.new(index.count) { |gid| Digest::SHA256.hexdigest(index[gid]) }
      end

      # The parsed table, or nil when the font lacks it or the loading mode
      # gates it out.
      def available_table(font, tag)
        return nil unless font.has_table?(tag)

        font.table(tag)
      rescue ArgumentError
        nil
      end
    end
  end
end

Fontisan::Engine.install(Fontisan::Reference)
