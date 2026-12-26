#!/usr/bin/env ruby
# frozen_string_literal: true

# Head-to-head benchmark/conformance matrix: fontisan vs fontTools,
# HarfBuzz, and fontkit on the fetched `ci` corpus.
#
#   bundle exec ruby benchmark/competitor_matrix.rb [--rounds N]
#
# Competitor tools are optional: each missing tool is reported as n/a.
# Fontkit needs Node and a resolvable `fontkit` package (NODE_PATH=...).

require "json"
require "open3"
require "optparse"
require "tmpdir"
require "fontisan"

module CompetitorMatrix
  ROOT = File.expand_path("..", __dir__)
  CORPUS = File.join(ROOT, "corpus")
  COMPETITORS = File.join(__dir__, "competitors")
  VALIDATOR = File.join(COMPETITORS, "validate_output.py")
  TEXT = "The quick brown fox jumps over the lazy dog 0123456789"
  FONTS = {
    ttf: "source-sans-3-regular-ttf/SourceSans3-Regular.ttf",
    otf: "source-sans-3-regular-otf/SourceSans3-Regular.otf",
    vf: "source-sans-3-vf-upright-ttf/SourceSans3VF-Upright.ttf",
    noto: "noto-sans-hinted-regular/NotoSans-Regular.ttf",
    woff2: "source-sans-3-regular-ttf-woff2/SourceSans3-Regular.ttf.woff2",
  }.freeze
  OPS = %i[parse_metadata subset_text vf_instance woff2_decode woff2_encode].freeze

  module_function

  def path(key)
    File.join(CORPUS, "fonts", FONTS.fetch(key))
  end

  def clock
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  def timed
    start = clock
    result = yield
    [clock - start, result]
  end

  def capture(*cmd)
    out, err, status = Open3.capture3(*cmd)
    raise "#{cmd.join(' ')} failed: #{err.lines.last(3).join}" unless status.success?

    out
  end

  def fontkit_available?
    _out, _err, status = Open3.capture3("node", "-e", "require('fontkit')")
    status.success?
  rescue StandardError
    false
  end

  def fonttools_available?
    return @fonttools_available if defined?(@fonttools_available)

    _out, _err, status = Open3.capture3("python3", "-c", "import fontTools")
    @fonttools_available = status.success?
  rescue StandardError
    @fonttools_available = false
  end

  def tool_versions
    {
      fontisan: Fontisan::VERSION,
      ruby: RUBY_DESCRIPTION,
      fonttools: tool_version do
        capture("python3", "-c", "import fontTools; print(fontTools.version)")
      end,
      harfbuzz: tool_version { capture("hb-subset", "--version") },
      fontkit: fontkit_version,
    }
  end

  def tool_version
    yield.strip
  rescue StandardError
    nil
  end

  def fontkit_version
    return nil unless fontkit_available?

    tool_version do
      capture(
        "node", "-e",
        "const fs=require('fs'),p=require('path');" \
        "let d=p.dirname(require.resolve('fontkit'));" \
        "while(!fs.existsSync(p.join(d,'package.json')))d=p.dirname(d);" \
        "console.log(JSON.parse(fs.readFileSync(p.join(d,'package.json'))).version)"
      )
    end
  end

  def fontisan_round(out_dir)
    ops = {}
    checks = {}

    t, checks[:metadata] = timed do
      %i[ttf otf vf noto].map do |key|
        data = Fontisan::Reference.read(path(key), mode: :metadata).first.data
        record = data["names"].find do |name|
          name["name_id"] == 1 && name["language_id"] == 1033
        end || data["names"].find { |name| name["name_id"] == 1 }
        [record && record["string"],
         data.dig("header_fields", "OS/2", "us_weight_class")]
      end
    end
    ops[:parse_metadata] = t

    t, bytes = timed do
      Fontisan::Reference.subset(path(:ttf), text: TEXT)
    end
    ops[:subset_text] = t
    checks[:subset_file] = File.join(out_dir, "fontisan-subset.ttf")
    File.binwrite(checks[:subset_file], bytes)

    t, bytes = timed do
      Fontisan::Reference.instance(path(:vf), coords: { "wght" => 700 })
    end
    ops[:vf_instance] = t
    checks[:vf_file] = File.join(out_dir, "fontisan-instance.ttf")
    File.binwrite(checks[:vf_file], bytes)

    t, tables = timed do
      Fontisan::Reference.read(path(:woff2), mode: :full).first.data["tables"].size
    end
    ops[:woff2_decode] = t
    checks[:woff2_decode_tables] = tables

    t, out = timed do
      file = File.join(out_dir, "fontisan-encode.woff2")
      Fontisan::Reference.convert(path(:ttf), to: :woff2, output: file)
      file
    end
    ops[:woff2_encode] = t
    checks[:woff2_encode_file] = out
    checks[:engine] = if Fontisan::Native.available?
                        "native (auto)"
                      elsif Fontisan::Ffi.available?
                        "ffi"
                      else
                        "ruby (no native extension loaded)"
                      end

    { ops: ops, checks: checks }
  end

  def python_worker
    worker = File.join(COMPETITORS, "fonttools_worker.py")
    lambda do |out_dir|
      payload = JSON.parse(capture("python3", worker, CORPUS, out_dir))
      normalize_round(payload)
    end
  end

  def harfbuzz_round(out_dir)
    ops = {}
    checks = {}

    t, file = timed do
      file = File.join(out_dir, "hb-subset.ttf")
      capture("hb-subset", "-t", TEXT, "-o", file, path(:ttf))
      file
    end
    ops[:subset_text] = t
    checks[:subset_file] = file

    t, file = timed do
      file = File.join(out_dir, "hb-instance.ttf")
      capture("hb-subset", "--variations=wght=700", "--unicodes=*",
              "-o", file, path(:vf))
      file
    end
    ops[:vf_instance] = t
    checks[:vf_file] = file

    begin
      t, file = timed do
        file = File.join(out_dir, "hb-decode.ttf")
        capture("hb-subset", "--unicodes=*", "-o", file, path(:woff2))
        file
      end
      ops[:woff2_decode] = t
      checks[:woff2_decode_file] = file
    rescue StandardError
      # HarfBuzz builds without WOFF2/brotli support cannot open the input.
    end

    { ops: ops, checks: checks }
  end

  def fontkit_worker
    worker = File.join(COMPETITORS, "fontkit_worker.js")
    lambda do |out_dir|
      payload = JSON.parse(capture("node", worker, CORPUS, out_dir))
      normalize_round(payload)
    end
  end

  def normalize_round(payload)
    ops = payload.fetch("ops", {}).transform_keys(&:to_sym)
    checks = payload.fetch("checks", {}).transform_keys(&:to_sym)
    { ops: ops, checks: checks }
  end

  def median(values)
    values = values.compact.sort
    return nil if values.empty?

    mid = values.size / 2
    values.size.odd? ? values[mid] : (values[mid - 1] + values[mid]) / 2.0
  end

  def validate(kind, file)
    return nil unless file && File.exist?(file)
    return nil unless fonttools_available?

    JSON.parse(capture("python3", VALIDATOR, kind.to_s, file, TEXT))
      .transform_keys(&:to_sym)
  rescue StandardError
    nil
  end

  def ms(seconds)
    return "n/a" if seconds.nil?

    format("%.1f ms", seconds * 1000)
  end

  def conformance_cell(kind, tool_checks, artifacts)
    case kind
    when :metadata
      metadata = tool_checks[:metadata]
      return "n/a" unless metadata

      expected = [[
        "Source Sans 3", 400
      ], ["Source Sans 3", 400], ["SourceSans3VF", 200], ["Noto Sans", 400]]
      metadata == expected ? "PASS" : "FAIL #{metadata.inspect}"
    when :subset_text
      report = validate(:subset, artifacts[:subset_file])
      return "n/a" unless report
      return "FAIL #{report[:error]}" unless report[:valid]

      details = "#{report[:glyphs]} glyphs, #{report[:bytes]} B"
      if report[:has_cmap] && report[:covers_text]
        "PASS (#{details})"
      else
        "PARTIAL (no standalone cmap; #{details})"
      end
    when :vf_instance
      report = validate(:vf, artifacts[:vf_file])
      return "n/a" unless report
      return "FAIL #{report[:error]}" unless report[:valid]

      ok = !report[:has_fvar] && report[:weight] == 700
      details = "fvar=#{report[:has_fvar]}, weight=#{report[:weight]}, " \
                "#{report[:glyphs]} glyphs"
      ok ? "PASS (#{details})" : "FAIL (#{details})"
    when :woff2_encode
      report = validate(:woff2, artifacts[:woff2_encode_file])
      return "n/a" unless report
      return "FAIL #{report[:error]}" unless report[:valid]

      "PASS (#{report[:tables].size} tables, #{report[:bytes]} B)"
    when :woff2_decode
      if artifacts[:woff2_decode_file]
        report = validate(:woff2, artifacts[:woff2_decode_file])
        if report && report[:valid]
          return "PASS (#{report[:tables].size} tables)"
        end

        return "FAIL #{report && report[:error]}"
      end
      if tool_checks[:woff2_decode_ok] || tool_checks[:woff2_decode_tables]
        "PASS"
      else
        "n/a"
      end
    end
  end

  def render(results, rounds, versions)
    lines = []
    lines << "## Head-to-head competitor matrix"
    lines << ""
    lines << "- fontisan #{versions[:fontisan]} (#{results.dig(:fontisan, :checks, :engine)}); #{versions[:ruby]}"
    lines << "- fontTools #{versions[:fonttools] || 'not installed'}; " \
             "#{versions[:harfbuzz] || 'hb-subset not installed'}; " \
             "fontkit #{versions[:fontkit] || 'not installed'}"
    lines << "- Corpus: fetched `ci` tier (`corpus/fonts`); rounds: #{rounds}; " \
             "median per operation. fontisan, fontTools and fontkit time the " \
             "operation inside their runtime; HarfBuzz uses the `hb-subset` " \
             "CLI, so its timing includes process startup. fontisan uses its " \
             "`auto` engine selection (native tier when the extension is loaded)."
    lines << ""
    lines << "| operation | fontisan | fontTools | HarfBuzz | fontkit | fastest |"
    lines << "|---|---:|---:|---:|---:|---|"
    OPS.each do |op|
      values = results.transform_values { |r| r[:ops][op] }
      fastest = values.compact.min_by { |_, v| v }
      winner = values.count { |_, v| v == fastest.last } == 1 ? fastest.first : "tie"
      cells = %i[fontisan fonttools harfbuzz fontkit].map { |tool| ms(values[tool]) }
      lines << "| #{op} | #{cells.join(' | ')} | #{winner} |"
    end
    lines << ""
    lines << "### Conformance"
    lines << ""
    lines << "| tool | metadata | subset_text | vf_instance | woff2_decode | woff2_encode |"
    lines << "|---|---|---|---|---|---|"
    %i[fontisan fonttools harfbuzz fontkit].each do |tool|
      entry = results[tool]
      next unless entry

      cells = %i[metadata subset_text vf_instance woff2_decode
                 woff2_encode].map do |kind|
        conformance_cell(kind, entry[:checks], entry[:artifacts])
      end
      lines << "| #{tool} | #{cells.join(' | ')} |"
    end
    lines.join("\n")
  end

  def run(rounds: 3)
    versions = tool_versions
    tools = { fontisan: method(:fontisan_round) }
    tools[:fonttools] = python_worker if fonttools_available?
    tools[:harfbuzz] = method(:harfbuzz_round) if
      Open3.capture3("hb-subset", "--version").last.success?
    tools[:fontkit] = fontkit_worker if fontkit_available?

    results = tools.keys.to_h { |tool| [tool, { runs: [], checks: {}, artifacts: {} }] }
    Dir.mktmpdir("fontisan-competitors") do |dir|
      rounds.times do |round|
        order = round.even? ? tools.keys : tools.keys.reverse
        order.each do |tool|
          out_dir = File.join(dir, "#{tool}-#{round}")
          Dir.mkdir(out_dir)
          round_result = tools[tool].call(out_dir)
          results[tool][:runs] << round_result[:ops]
          results[tool][:checks] = round_result[:checks]
          results[tool][:artifacts] = artifacts_of(tool, round_result[:checks])
        end
      end

      medians = results.to_h do |tool, data|
        ops = OPS.to_h do |op|
          [op, median(data[:runs].map { |r| r[op] })]
        end
        [tool, { ops: ops }]
      end
      conformance = results.to_h do |tool, data|
        [tool, { checks: data[:checks], artifacts: data[:artifacts] }]
      end
      # Merge medians back into the structure used by render.
      merged = conformance.to_h do |tool, data|
        [tool, data.merge(ops: medians[tool][:ops])]
      end
      render(merged, rounds, versions)
    end
  end

  def artifacts_of(_tool, checks)
    {
      subset_file: checks[:subset_file],
      vf_file: checks[:vf_file],
      woff2_encode_file: checks[:woff2_encode_file],
      woff2_decode_file: checks[:woff2_decode_file],
    }
  end
end

if __FILE__ == $PROGRAM_NAME
  rounds = 3
  OptionParser.new do |opts|
    opts.on("--rounds N", Integer, "rounds (default 3)") { |n| rounds = n }
  end.parse!

  puts CompetitorMatrix.run(rounds: rounds)
end
