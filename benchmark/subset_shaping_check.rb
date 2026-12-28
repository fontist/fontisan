#!/usr/bin/env ruby
# frozen_string_literal: true

# Subset shaping and table-size harness (fontist/fontisan#506, #511).
#
#   bundle exec ruby benchmark/subset_shaping_check.rb [--font PATH] [--strict]
#
# Report-only by default. Compares HarfBuzz shaping positions of the original
# font and the default layout-aware web subset over kerning/ligature and
# mark-attachment fixtures, checks the Source Sans 3 artifact-size target, and
# prints the subset table-size breakdown. With --strict, exits non-zero when
# shaping positions differ or the size target is missed.

require "digest"
require "open3"
require "optparse"
require "tmpdir"
require "fontisan"

module SubsetShapingCheck
  ROOT = File.expand_path("..", __dir__)
  DEFAULT_FONT = File.join(
    ROOT, "corpus/fonts/source-sans-3-regular-ttf/SourceSans3-Regular.ttf"
  )
  VF_FONT = File.join(
    ROOT, "corpus/fonts/source-sans-3-vf-upright-ttf/SourceSans3VF-Upright.ttf"
  )
  BENCHMARK_TEXT = "The quick brown fox jumps over the lazy dog 0123456789"
  # Fontisan's web-subset artifact-size target for the benchmark request (#497).
  SIZE_LIMIT = 25_000
  SHAPING_FIXTURES = {
    "kerning/ligature" => "AVATAR To office fi fl The quick brown fox",
    "marks" => "x\u0301z\u0308 q\u0302",
  }.freeze
  VF_TEXT = "AVATAR To office fi fl The quick brown fox éàü é"

  module_function

  def capture(*cmd)
    out, err, status = Open3.capture3(*cmd)
    raise "#{cmd.join(' ')} failed: #{err.lines.last(3).join}" unless status.success?

    out
  end

  def hb_shape_available?
    capture("hb-shape", "--version")
    true
  rescue StandardError
    false
  end

  def shape_positions(path, text)
    out = capture("hb-shape", "--no-glyph-names", path, text)
    out.strip.scan(/(\d+)=([^|]+)/).map { |_gid, position| position }
  end

  def table_sizes(path)
    face = Fontisan::Reference.tables(path).first
    face.tables.to_h { |table| [table.tag, table.length.to_i] }
  end

  def size_line(sizes)
    ordered = %w[GPOS GSUB GDEF post name glyf loca hmtx cmap].filter_map do |tag|
      "#{tag}=#{sizes[tag]}" if sizes.key?(tag)
    end
    ordered.join(" ")
  end

  def subset_file(dir, name, font, text)
    path = File.join(dir, "#{name}.ttf")
    File.binwrite(path, Fontisan::Reference.subset(font, text: text))
    path
  end

  def shape_case(font, text, subset_path)
    original = shape_positions(font, text)
    subset = shape_positions(subset_path, text)
    return [true, "PASS (#{original.size} positioned glyphs)"] if original == subset

    first = (0...[original.size, subset.size].max).find do |index|
      original[index] != subset[index]
    end
    [false, "FAIL first difference at glyph #{first} " \
            "(original=#{original[first].inspect}, subset=#{subset[first].inspect}; " \
            "lengths #{original.size}/#{subset.size}); " \
            "original=#{original.first(6).join('|')} subset=#{subset.first(6).join('|')}"]
  end

  def run_shaping_fixtures(dir, font, strict)
    failures = 0
    SHAPING_FIXTURES.each_with_index do |(name, text), index|
      subset_path = subset_file(dir, "shape#{index}", font, text)
      ok, detail = shape_case(font, text, subset_path)
      puts "shaping #{name}: #{detail}"
      failures += 1 unless ok
    end
    if font != VF_FONT && File.file?(VF_FONT)
      subset_path = subset_file(dir, "shape-vf", VF_FONT, VF_TEXT)
      ok, detail = shape_case(VF_FONT, VF_TEXT, subset_path)
      puts "shaping variable: #{detail}"
      failures += 1 unless ok
    end
    strict ? failures : 0
  end

  def run(font:, strict:, size_limit:)
    unless File.file?(font)
      warn "font not found: #{font} (fetch with `bundle exec rake corpus:fetch`)"
      return 2
    end

    Dir.mktmpdir("fontisan-subset-shaping") do |dir|
      subset_path = subset_file(dir, "size", font, BENCHMARK_TEXT)
      bytes = File.binread(subset_path)
      sizes = table_sizes(subset_path)
      puts "font: #{font}"
      puts "subset: #{bytes.bytesize} B"
      puts "table sizes: #{size_line(sizes)}"
      hidden = sizes.except("GPOS", "GSUB", "GDEF", "post", "name", "glyf", "loca", "hmtx", "cmap")
      puts "hidden tables: #{hidden.map { |k, v| "#{k}=#{v}" }.join(' ')}"

      size_ok = font != DEFAULT_FONT || bytes.bytesize <= size_limit
      puts "size: #{size_ok ? 'PASS' : 'FAIL'} (#{bytes.bytesize} #{size_ok ? '<=' : '>'} #{size_limit} B)"
      failures = size_ok ? 0 : 1

      unless hb_shape_available?
        puts "shaping: n/a (hb-shape not installed)"
        return strict && !size_ok ? 1 : 0
      end

      failures += run_shaping_fixtures(dir, font, strict)
      return 0 unless strict && failures.positive?

      1
    end
  end
end

if __FILE__ == $PROGRAM_NAME
  font = SubsetShapingCheck::DEFAULT_FONT
  strict = false
  size_limit = SubsetShapingCheck::SIZE_LIMIT
  OptionParser.new do |opts|
    opts.on("--font PATH", "source font (default: ci corpus Source Sans 3)") { |path| font = path }
    opts.on("--size-limit N", Integer, "artifact-size target in bytes (default: #{size_limit})") do |n|
      size_limit = n
    end
    opts.on("--strict", "fail on shaping mismatch or size overrun") { strict = true }
  end.parse!

  exit SubsetShapingCheck.run(font: font, strict: strict, size_limit: size_limit)
end
