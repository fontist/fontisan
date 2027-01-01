# frozen_string_literal: true

module Fontisan
  module Reference
    # Typed results for the Reference operations.
    #
    # Every value object wraps the canonical JSON-ready Hash the engine tiers
    # produce (sorted String keys — see docs/reference-facade.md) and exposes
    # named accessors over it. `data` is that canonical Hash: it is what the
    # goldens serialize, not a navigation API.
    class Value
      attr_reader :data

      def initialize(data)
        @data = deep_freeze(data)
        freeze
      end

      def ==(other)
        other.class == self.class && other.data == data
      end
      alias eql? ==

      def hash
        [self.class, data].hash
      end

      def inspect
        "#<#{self.class.name} #{data.inspect}>"
      end

      private

      def deep_freeze(value)
        case value
        when Hash
          value.each do |key, item|
            deep_freeze(key)
            deep_freeze(item)
          end
          value.freeze
        when Array
          value.each { |item| deep_freeze(item) }
          value.freeze
        when String
          value.freeze
        else
          value
        end
      end

      def wrap(value, klass)
        return nil if value.nil?
        return value if value.is_a?(klass)

        klass.new(value)
      end

      def wrap_list(values, klass)
        Array(values).map { |value| wrap(value, klass) }
      end
    end

    # One table digest of a read face ({.read} `tables`).
    class TableDigest < Value
      def tag
        data["tag"]
      end

      def length
        data["length"]
      end

      def sha256
        data["sha256"]
      end

      def error
        data["error"]
      end
    end

    # One name record of a read face ({.read} `names`).
    class NameRecord < Value
      def platform_id
        data["platform_id"]
      end

      def encoding_id
        data["encoding_id"]
      end

      def language_id
        data["language_id"]
      end

      def name_id
        data["name_id"]
      end

      def string
        data["string"]
      end
    end

    # The cmap digest of a read face ({.read} `cmap`).
    class CmapDigest < Value
      def count
        data["count"]
      end

      def sha256
        data["sha256"]
      end

      def subtable_formats
        data["subtable_formats"]
      end
    end

    # One variation axis of a read face ({.read} `fvar.axes`).
    class FvarAxis < Value
      def axis_tag
        data["axis_tag"]
      end

      def min_value_raw
        data["min_value_raw"]
      end

      def default_value_raw
        data["default_value_raw"]
      end

      def max_value_raw
        data["max_value_raw"]
      end

      def flags
        data["flags"]
      end

      def axis_name_id
        data["axis_name_id"]
      end
    end

    # One named instance of a read face ({.read} `fvar.instances`).
    class FvarInstance < Value
      def name_id
        data["name_id"]
      end

      def flags
        data["flags"]
      end

      def postscript_name_id
        data["postscript_name_id"]
      end

      def coordinates_raw
        data["coordinates_raw"]
      end
    end

    # The fvar data of a read face ({.read} `fvar`).
    class FvarData < Value
      def axes
        wrap_list(data["axes"], FvarAxis)
      end

      def instances
        wrap_list(data["instances"], FvarInstance)
      end
    end

    # The outline summary of a read face ({.read} `outlines`).
    class OutlineSummary < Value
      def kind
        data["kind"]
      end

      def count
        data["count"]
      end

      def digest
        data["digest"]
      end

      def error
        data["error"]
      end
    end

    # The hmtx digest of a read face ({.read} `hmtx_metrics`).
    class HmtxMetrics < Value
      def count
        data["count"]
      end

      def sha256
        data["sha256"]
      end

      def error
        data["error"]
      end
    end

    # The post table digest of a read face ({.read} `post`).
    class PostData < Value
      # Explicit readers (not define_method): methods defined with a Proc are
      # not callable from a non-main Ractor unless the Proc is shareable.
      def version_raw = data["version_raw"]

      def italic_angle_raw = data["italic_angle_raw"]

      def underline_position = data["underline_position"]

      def underline_thickness = data["underline_thickness"]

      def is_fixed_pitch = data["is_fixed_pitch"] # rubocop:disable Naming/PredicatePrefix

      def min_mem_type42 = data["min_mem_type42"]

      def max_mem_type42 = data["max_mem_type42"]

      def min_mem_type1 = data["min_mem_type1"]

      def max_mem_type1 = data["max_mem_type1"]

      def glyph_name_count = data["glyph_name_count"]

      def glyph_names_sha256 = data["glyph_names_sha256"]

      def glyph_names_error = data["glyph_names_error"]
    end

    # One layout table (GSUB or GPOS) of a read face ({.read} `layout`).
    class LayoutTable < Value
      def scripts
        data["scripts"]
      end

      # script tag => feature tags
      def features
        data["features"]
      end
    end

    # The GSUB / GPOS layout data of a read face ({.read} `layout`).
    class LayoutData < Value
      def gsub
        wrap(data["GSUB"], LayoutTable)
      end

      def gpos
        wrap(data["GPOS"], LayoutTable)
      end
    end

    # The per-table variation digests of a read face ({.read} `variation`).
    class VariationData < Value
      def gvar = data["gvar"]

      def hvar = data["HVAR"]

      def vvar = data["VVAR"]

      def mvar = data["MVAR"]

      def stat = data["STAT"]
    end

    # One table directory entry of {.tables}.
    class TableInfo < Value
      def tag
        data["tag"]
      end

      def length
        data["length"]
      end
    end

    # One table-directory face of {.tables}.
    class TableListFace < Value
      def index
        data["index"]
      end

      def format
        data["format"]
      end

      def tables
        wrap_list(data["tables"], TableInfo)
      end
    end

    # One lightweight metadata face of {.metadata}.
    class MetadataFace < Value
      def index
        data["index"]
      end

      def format
        data["format"]
      end

      def family_name
        data["family_name"]
      end

      def subfamily_name
        data["subfamily_name"]
      end

      def full_name
        data["full_name"]
      end

      def postscript_name
        data["postscript_name"]
      end

      def typographic_family_name
        data["typographic_family_name"]
      end

      def typographic_subfamily_name
        data["typographic_subfamily_name"]
      end

      def wws_family_name
        data["wws_family_name"]
      end

      def wws_subfamily_name
        data["wws_subfamily_name"]
      end

      def weight_class
        data["weight_class"]
      end

      def width_class
        data["width_class"]
      end

      def italic?
        data["italic"]
      end

      def bold?
        data["bold"]
      end

      def units_per_em
        data["units_per_em"]
      end

      def glyph_count
        data["glyph_count"]
      end
    end

    # One face of {.read}.
    class ReadFace < Value
      def index
        data["index"]
      end

      def format
        data["format"]
      end

      def mode
        data["mode"]
      end

      def lazy?
        data["lazy"]
      end

      def file_sha256
        data["file_sha256"]
      end

      def tables
        wrap_list(data["tables"], TableDigest)
      end

      def names
        wrap_list(data["names"], NameRecord)
      end

      # Table tag => its parsed header field snapshot (dynamic per table).
      def header_fields
        data["header_fields"]
      end

      def cmap
        wrap(data["cmap"], CmapDigest)
      end

      def fvar
        wrap(data["fvar"], FvarData)
      end

      def outlines
        wrap(data["outlines"], OutlineSummary)
      end

      def hmtx_metrics
        wrap(data["hmtx_metrics"], HmtxMetrics)
      end

      def post
        wrap(data["post"], PostData)
      end

      def layout
        wrap(data["layout"], LayoutData)
      end

      def variation
        wrap(data["variation"], VariationData)
      end
    end

    # The per-glyph outline hashes of {.outline_hashes}.
    class OutlineHashes < Value
      def kind
        data["kind"]
      end

      def hashes
        data["hashes"]
      end
    end

    # One variation axis of an audit report ({.audit} `axes`).
    class AuditAxis < Value
      def tag
        data["tag"]
      end

      def name_id
        data["name_id"]
      end

      def min_value_raw
        data["min_value_raw"]
      end

      def default_value_raw
        data["default_value_raw"]
      end

      def max_value_raw
        data["max_value_raw"]
      end
    end

    # One validation issue of an audit report ({.audit} `validation_issues`).
    class ValidationIssue < Value
      def category
        data["category"]
      end

      def location
        data["location"]
      end

      def message
        data["message"]
      end

      def severity
        data["severity"]
      end
    end

    # The validation summary of an audit report ({.audit} `validation_summary`).
    class ValidationSummary < Value
      def error_count
        data["error_count"]
      end

      def warning_count
        data["warning_count"]
      end

      def info_count
        data["info_count"]
      end

      def fatal_count
        data["fatal_count"]
      end

      def total
        data["total"]
      end

      def passed?
        data["passed"]
      end
    end

    # One canonical audit report per face ({.audit}).
    class AuditReport < Value
      def source_file
        data["source_file"]
      end

      def source_sha256
        data["source_sha256"]
      end

      def source_format
        data["source_format"]
      end

      def font_index
        data["font_index"]
      end

      def num_fonts_in_source
        data["num_fonts_in_source"]
      end

      def family_name
        data["family_name"]
      end

      def subfamily_name
        data["subfamily_name"]
      end

      def full_name
        data["full_name"]
      end

      def postscript_name
        data["postscript_name"]
      end

      def version
        data["version"]
      end

      def font_revision_raw
        data["font_revision_raw"]
      end

      def weight_class
        data["weight_class"]
      end

      def width_class
        data["width_class"]
      end

      def italic?
        data["italic"]
      end

      def bold?
        data["bold"]
      end

      def panose
        data["panose"]
      end

      def variable?
        data["is_variable"]
      end

      def axes
        wrap_list(data["axes"], AuditAxis)
      end

      def total_codepoints
        data["total_codepoints"]
      end

      def total_glyphs
        data["total_glyphs"]
      end

      def cmap_subtables
        data["cmap_subtables"]
      end

      def opentype_scripts
        data["opentype_scripts"]
      end

      def features
        data["features"]
      end

      def validation_issues
        wrap_list(data["validation_issues"], ValidationIssue)
      end

      def validation_summary
        wrap(data["validation_summary"], ValidationSummary)
      end
    end

    # The class and message of an error recorded in a row.
    class ErrorInfo < Value
      def error_class
        data["class"]
      end

      def message
        data["message"]
      end

      def cause
        wrap(data["cause"], ErrorInfo)
      end
    end

    # One entry of {.audit_dir}: a file's faces or its audit error.
    class AuditDirRow < Value
      def path
        data["path"]
      end

      def faces
        wrap_list(data["faces"], AuditReport)
      end

      def error
        wrap(data["error"], ErrorInfo)
      end

      def served_by
        data["served_by"]
      end
    end

    # fontist's six names of a scan row.
    class ScanNames < Value
      def family_name = data["family_name"]

      def full_name = data["full_name"]

      def subfamily_name = data["subfamily_name"]

      def preferred_family = data["preferred_family"]

      def preferred_subfamily = data["preferred_subfamily"]

      def postscript_name = data["postscript_name"]
    end

    # One variable instance of a scan row ({.scan} `variable_instances`).
    class VariableInstance < Value
      def family
        data["family"]
      end

      def style
        data["style"]
      end

      def full_name
        data["full_name"]
      end
    end

    # One validation issue of a scan row ({.scan} `validation.issues`).
    class ScanIssue < Value
      def severity
        data["severity"]
      end

      def category
        data["category"]
      end

      def message
        data["message"]
      end

      def location
        data["location"]
      end
    end

    # The indexability validation of a scan row ({.scan} `validation`).
    class ScanValidation < Value
      def profile
        data["profile"]
      end

      def valid?
        data["valid"]
      end

      def status
        data["status"]
      end

      def issues
        wrap_list(data["issues"], ScanIssue)
      end

      def error_summary
        data["error_summary"]
      end
    end

    # The error slots of a scan row ({.scan} `errors`).
    class ScanErrors < Value
      def font_file
        wrap(data["font_file"], ErrorInfo)
      end

      def collection_file
        wrap(data["collection_file"], ErrorInfo)
      end

      def collection_member
        wrap(data["collection_member"], ErrorInfo)
      end
    end

    # One scan row ({.scan}): one per font face.
    class ScanRow < Value
      def path
        data["path"]
      end

      def collection_index
        data["collection_index"]
      end

      def sha256
        data["sha256"]
      end

      def format
        data["format"]
      end

      def collection?
        data["is_collection"]
      end

      def num_faces
        data["num_faces"]
      end

      def fvar?
        data["has_fvar"]
      end

      def names
        wrap(data["names"], ScanNames)
      end

      def english_names
        wrap(data["english_names"], ScanNames)
      end

      def variable_instances
        wrap_list(data["variable_instances"], VariableInstance)
      end

      def validation
        wrap(data["validation"], ScanValidation)
      end

      def errors
        wrap(data["errors"], ScanErrors)
      end

      def served_by
        data["served_by"]
      end
    end

    # The name facts of a face ({.facts} `names`).
    class FaceNames < Value
      def family
        data["family"]
      end

      def style
        data["style"]
      end

      def legacy_family
        data["legacy_family"]
      end

      def legacy_style
        data["legacy_style"]
      end

      def legacy_family_split?
        data["legacy_family_split"]
      end

      def wws
        data["wws"]
      end

      def wws_family
        wws&.first
      end

      def wws_style
        wws&.last
      end

      def family_aliases
        data["family_aliases"]
      end

      def style_aliases
        data["style_aliases"]
      end

      def full_name
        data["full_name"]
      end

      def postscript_name
        data["postscript_name"]
      end
    end

    # One variation axis of a variable face ({.facts} `axes`): tag, the
    # 16.16 Fixed min/default/max user values and the axis name id.
    class FaceAxis < Value
      def tag
        data["tag"]
      end

      def min_raw
        data["min_raw"]
      end

      def default_raw
        data["default_raw"]
      end

      def max_raw
        data["max_raw"]
      end

      def name_id
        data["name_id"]
      end
    end

    # The style traits of a face ({.facts} `traits`).
    class FaceTraits < Value
      def weight
        data["weight"]
      end

      def italic?
        data["italic"]
      end
    end

    # The kind of a face ({.facts} `kind`): format, class and PANOSE numbers.
    class FaceKind < Value
      def format
        data["format"]
      end

      def class
        data["class"]
      end

      def panose
        data["panose"]
      end
    end

    # The menu group of a face ({.facts} `group`).
    class FaceGroup < Value
      def group
        data["group"]
      end

      def native
        data["native"]
      end

      def native_family
        data["native"]
      end
    end

    # The line metrics of a face ({.facts} `line_metrics`), in font units.
    class FaceLineMetrics < Value
      def units_per_em
        data["units_per_em"]
      end

      def ascent
        data["ascent"]
      end

      def descent
        data["descent"]
      end

      def leading
        data["leading"]
      end

      def typo_ascent
        data["typo_ascent"]
      end

      def cap_height
        data["cap_height"]
      end

      def x_height
        data["x_height"]
      end
    end

    # The vertical metrics and ideographic boxes of a face ({.facts}
    # `vertical`), in font units, y up.
    class FaceVertical < Value
      def em_box
        data["em_box"]
      end

      def em_box_source
        data["em_box_source"]
      end

      def declared_em_box
        data["declared_em_box"]
      end

      def ideographic_em_box
        data["ideographic_em_box"]
      end

      def icf_box
        data["icf_box"]
      end
    end

    # The feature inventory of a face ({.facts} `features`).
    class FaceFeatures < Value
      def tags
        data["tags"]
      end

      def stylistic_sets
        data["stylistic_sets"]
      end
    end

    # The character coverage summary of a face ({.facts} `coverage`).
    class FaceCoverage < Value
      def codepoints
        data["codepoints"]
      end

      # Sorted inclusive [start, end] codepoint ranges (capped at 8,192 in the
      # canonical document; check {#ranges_truncated?}).
      def ranges
        data["ranges"]
      end

      # Whether the range list was capped at the engine's 8,192 entries.
      def ranges_truncated?
        data["ranges_truncated"] == true
      end
    end

    # One face of {.facts}: names, traits, kind/PANOSE/group, line and vertical
    # metrics, features and coverage.
    class FaceFacts < Value
      def index
        data["index"]
      end

      def format
        data["format"]
      end

      def names
        wrap(data["names"], FaceNames)
      end

      def family
        names&.family
      end

      def style
        names&.style
      end

      def postscript_name
        names&.postscript_name
      end

      def traits
        wrap(data["traits"], FaceTraits)
      end

      def kind
        wrap(data["kind"], FaceKind)
      end

      def group
        wrap(data["group"], FaceGroup)
      end

      def line_metrics
        wrap(data["line_metrics"], FaceLineMetrics)
      end

      def vertical
        wrap(data["vertical"], FaceVertical)
      end

      def features
        wrap(data["features"], FaceFeatures)
      end

      def variable?
        data["variable"]
      end

      def axes
        wrap_list(data["axes"], FaceAxis)
      end

      def named_instance_count
        data["named_instance_count"]
      end

      def coverage
        wrap(data["coverage"], FaceCoverage)
      end
    end

    # The result of {.convert}: the ConvertCommand result fields.
    class ConvertResult < Value
      def success?
        data[:success]
      end

      def input_path
        data[:input_path]
      end

      def output_path
        data[:output_path]
      end

      def source_format
        data[:source_format]
      end

      def target_format
        data[:target_format]
      end

      def input_size
        data[:input_size]
      end

      def output_size
        data[:output_size]
      end

      def variation_strategy
        data[:variation_strategy]
      end

      def num_fonts
        data[:num_fonts]
      end
    end
  end
end
