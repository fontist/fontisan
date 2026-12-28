#!/usr/bin/env ruby
# frozen_string_literal: true

# Subset shaping and table-size harness (fontist/fontisan#506).
#
#   bundle exec ruby benchmark/subset_shaping_check.rb [--font PATH] [--strict]
#
# Report-only by default. Compares HarfBuzz shaping positions of the original
# font and the fontisan web subset, and prints the subset table-size breakdown.
# With --strict, exits non-zero when shaping positions differ.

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
  BENCHMARK_TEXT = "The quick brown fox jumps over the lazy dog 0123456789"
  SHAPING_TEXT = "AVATAR To office fi fl The quick brown fox"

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

  def size_line(path, sizes)
    total = File.size(path)
    ordered = %w[GPOS GSUB GDEF post name glyf loca hmtx cmap].filter_map do |tag|
      "#{tag}=#{sizes[tag]}" if sizes.key?(tag)
    end
    "total=#{total} B; #{ordered.join(' ')}"
  end

  def run(font:, strict:)
    unless File.file?(font)
      warn "font not found: #{font} (fetch with `bundle exec rake corpus:fetch`)"
      return 2
    end

    Dir.mktmpdir("fontisan-subset-shaping") do |dir|
      subset_path = File.join(dir, "subset.ttf")
      bytes = Fontisan::Reference.subset(font, text: BENCHMARK_TEXT)
      File.binwrite(subset_path, bytes)

      sizes = table_sizes(subset_path)
      puts "font: #{font}"
      puts "subset: #{bytes.bytesize} B"
      puts "table sizes: #{size_line(subset_path, sizes)}"
      puts "hidden tables: #{sizes.except('GPOS', 'GSUB', 'GDEF', 'post', 'name', 'glyf', 'loca', 'hmtx', 'cmap').map { |k, v| "#{k}=#{v}" }.join(' ')}"

      unless hb_shape_available?
        puts "shaping: n/a (hb-shape not installed)"
        return 0
      end

      # The shaping fixture has glyphs the size request does not (AVATAR, office,
      # fi, fl), so the subset it is shaped through must be built from it too.
      shape_subset_path = File.join(dir, "subset-shaping.ttf")
      shape_bytes = Fontisan::Reference.subset(font, text: SHAPING_TEXT)
      File.binwrite(shape_subset_path, shape_bytes)

      original = shape_positions(font, SHAPING_TEXT)
      subset = shape_positions(shape_subset_path, SHAPING_TEXT)
      if original == subset
        puts "shaping: PASS (#{original.size} positioned glyphs)"
        return 0
      end

      first = (0...[original.size, subset.size].max).find do |index|
        original[index] != subset[index]
      end
      puts "shaping: FAIL first difference at glyph #{first} " \
           "(original=#{original[first].inspect}, subset=#{subset[first].inspect}; " \
           "lengths #{original.size}/#{subset.size})"
      puts "original: #{original.first(12).join('|')}"
      puts "subset:   #{subset.first(12).join('|')}"
      strict ? 1 : 0
    end
  end
end

if __FILE__ == $PROGRAM_NAME
  font = SubsetShapingCheck::DEFAULT_FONT
  strict = false
  OptionParser.new do |opts|
    opts.on("--font PATH", "source font (default: ci corpus Source Sans 3)") { |path| font = path }
    opts.on("--strict", "fail on shaping mismatch") { strict = true }
  end.parse!

  exit SubsetShapingCheck.run(font: font, strict: strict)
end
