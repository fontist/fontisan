# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"
require "fontisan/ufo/font"

RSpec.describe Fontisan::Ufo::Reader do
  def write_ufo(dir, layercontents: nil, glyph_dirs: nil)
    FileUtils.mkpath(dir)
    File.write(File.join(dir, "metainfo.plist"),
               Fontisan::Ufo::Plist.emit("formatVersion" => 3))
    if layercontents
      File.write(File.join(dir, "layercontents.plist"),
                 Fontisan::Ufo::Plist.emit(layercontents))
    end
    (glyph_dirs || { "glyphs" => ["A"] }).each do |rel_dir, names|
      glyph_dir = File.join(dir, rel_dir)
      FileUtils.mkpath(glyph_dir)
      contents = names.to_h { |name| [name, "#{name}.glif"] }
      File.write(File.join(glyph_dir, "contents.plist"),
                 Fontisan::Ufo::Plist.emit(contents))
      names.each do |name|
        File.write(File.join(glyph_dir, "#{name}.glif"), <<~GLIF)
          <glyph name="#{name}" format="2">
            <advance width="500"/>
            <outline><contour><point x="0" y="0" type="line"/></contour></outline>
          </glyph>
        GLIF
      end
    end
    dir
  end

  it "reads UFO 3 layercontents pairs without duplicating glyphs" do
    Dir.mktmpdir do |tmp|
      dir = write_ufo(tmp, layercontents: [["public.default", "glyphs"]])
      font = Fontisan::Ufo::Font.open(dir)

      expect(font.layers.size).to eq(1)
      expect(font.glyphs.keys).to eq(["A"])
      expect(font.glyph("A").contours.first.points.size).to eq(1)
    end
  end

  it "resolves non-default layer directories from layercontents" do
    Dir.mktmpdir do |tmp|
      dir = write_ufo(
        tmp,
        layercontents: [
          ["public.default", "glyphs"],
          ["public.background", "glyphs.public.background"],
        ],
        glyph_dirs: {
          "glyphs" => ["A"],
          "glyphs.public.background" => ["A", "B"],
        },
      )
      font = Fontisan::Ufo::Font.open(dir)

      expect(font.layers.size).to eq(2)
      expect(font.glyphs.keys).to eq(["A"])
      background = font.layers["public.background"]
      expect(background.glyphs.keys).to contain_exactly("A", "B")
    end
  end

  it "keeps supporting plain layer-name lists and glyphs/<layer> dirs" do
    Dir.mktmpdir do |tmp|
      dir = write_ufo(
        tmp,
        layercontents: ["public.default", "background"],
        glyph_dirs: {
          "glyphs" => ["A"],
          "glyphs/background" => ["B"],
        },
      )
      font = Fontisan::Ufo::Font.open(dir)

      expect(font.layers.size).to eq(2)
      expect(font.glyphs.keys).to eq(["A"])
      expect(font.layers["background"].glyphs.keys).to eq(["B"])
    end
  end

  it "reads a single-layer UFO without layercontents.plist" do
    Dir.mktmpdir do |tmp|
      dir = write_ufo(tmp)
      font = Fontisan::Ufo::Font.open(dir)

      expect(font.layers.size).to eq(1)
      expect(font.glyphs.keys).to eq(["A"])
    end
  end

  it "round-trips a multi-layer font written by Writer" do
    Dir.mktmpdir do |tmp|
      font = Fontisan::Ufo::Font.new
      font.ufo_version = 3
      a = Fontisan::Ufo::Glyph.new(name: "A")
      a.width = 500
      b = Fontisan::Ufo::Glyph.new(name: "B")
      font.layers.default_layer.add(a)
      font.layers.add("background").add(b)

      dir = File.join(tmp, "RoundTrip.ufo")
      Fontisan::Ufo::Writer.new(font).write(dir)
      reopened = Fontisan::Ufo::Font.open(dir)

      expect(reopened.glyphs.keys).to eq(["A"])
      expect(reopened.layers["background"].glyphs.keys).to eq(["B"])
    end
  end
end
