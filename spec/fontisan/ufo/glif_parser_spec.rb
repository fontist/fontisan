# frozen_string_literal: true

require "spec_helper"
require "fontisan/ufo/glyph"
require "fontisan/ufo/glif_parser"

RSpec.describe Fontisan::Ufo::GlifParser do
  def parse_with_dom(xml)
    root = Moxml.parse(xml).root
    Fontisan::Ufo::Glyph.new(name: root["name"]).tap { |g| g.read_from(root) }
  end

  def snapshot(glyph)
    {
      name: glyph.name,
      width: glyph.width,
      height: glyph.height,
      unicodes: glyph.unicodes,
      note: glyph.note,
      lib: glyph.lib.data,
      contours: glyph.contours.map do |contour|
        contour.points.map { |p| [p.x, p.y, p.type, p.smooth] }
      end,
      components: glyph.components.map do |component|
        [component.base_glyph, component.transformation&.to_a,
         component.identifier]
      end,
      anchors: glyph.anchors.map do |a|
        [a.x, a.y, a.name, a.identifier]
      end,
      guidelines: glyph.guidelines.map do |g|
        [g.x, g.y, g.angle, g.name, g.identifier]
      end,
      images: glyph.images.map do |i|
        [i.file_name, i.transformation&.to_a, i.color]
      end,
    }
  end

  let(:xml) do
    <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <!-- test glyph -->
      <glyph name="A&amp;B" format="2">
        <advance width="600" height="800"/>
        <unicode hex="0041"/>
        <unicode hex="1F600"/>
        <unicode hex="0062"/>
        <anchor x="250" y="500" name="top" identifier="a1"/>
        <anchor x="300" name="bottom"/>
        <guideline x="100" y="0" angle="90" name="vstem" identifier="g1"/>
        <guideline y="700"/>
        <image fileName="bg.png" xScale="2" xOffset="5" color="1,0,0,1"/>
        <outline>
          <contour identifier="c1">
            <point x="0" y="0" type="line"/>
            <point x="100" y="0" type="line" smooth="yes"/>
            <point x="120" y="40"/>
            <point x="80" y="90" type="curve"/>
          </contour>
          <contour>
            <point x="10" y="10" type="qcurve"/>
          </contour>
          <component base="B" xScale="1.5" xyScale="0.25" yxScale="-0.25" yScale="1.5" xOffset="10" yOffset="-20" identifier="comp1"/>
        </outline>
        <lib>
          <dict>
            <key>public.markColor</key>
            <string>0,1,0,1</string>
            <key>com.example.count</key>
            <integer>42</integer>
            <key>com.example.ratio</key>
            <real>1.25</real>
            <key>com.example.flag</key>
            <true/>
            <key>com.example.off</key>
            <false/>
            <key>com.example.list</key>
            <array>
              <string>a&amp;b</string>
              <integer>7</integer>
              <dict><key>nested</key><string>yes</string></dict>
            </array>
            <key>com.example.empty</key>
            <string/>
          </dict>
        </lib>
        <note>note &lt;with&gt; &amp; entities &#65;</note>
      </glyph>
    XML
  end

  it "matches the DOM reader for a full glif document" do
    expect(snapshot(described_class.parse(xml)))
      .to eq(snapshot(parse_with_dom(xml)))
  end

  it "parses glyph metadata, lib and note" do
    glyph = described_class.parse(xml)
    expect(glyph.name).to eq("A&B")
    expect([glyph.width, glyph.height]).to eq([600.0, 800.0])
    expect(glyph.unicodes).to eq([0x41, 0x1F600, 0x62])
    expect(glyph.note).to eq("note <with> & entities A")
    expect(glyph.lib["public.markColor"]).to eq("0,1,0,1")
    expect(glyph.lib["com.example.count"]).to eq(42)
    expect(glyph.lib["com.example.ratio"]).to eq(1.25)
    expect(glyph.lib["com.example.flag"]).to be(true)
    expect(glyph.lib["com.example.off"]).to be(false)
    expect(glyph.lib["com.example.empty"]).to eq("")
    expect(glyph.lib["com.example.list"])
      .to eq(["a&b", 7, { "nested" => "yes" }])
  end

  it "parses outline points, components, anchors, guidelines and images" do
    glyph = described_class.parse(xml)
    first = glyph.contours.first.points
    expect(glyph.contours.size).to eq(2)
    expect(first.map { |p| [p.x, p.y, p.type, p.smooth] }).to eq(
      [
        [0.0, 0.0, "line", false],
        [100.0, 0.0, "line", true],
        [120.0, 40.0, "offcurve", false],
        [80.0, 90.0, "curve", false],
      ],
    )
    expect(glyph.contours.last.points.first.type).to eq("qcurve")
    component = glyph.components.first
    expect(component.base_glyph).to eq("B")
    expect(component.identifier).to eq("comp1")
    expect(component.transformation.to_a).to eq([1.5, 0.25, -0.25, 1.5, 10.0, -20.0])
    expect(glyph.anchors.map { |a| [a.x, a.y, a.name] })
      .to eq([[250.0, 500.0, "top"], [300.0, 0.0, "bottom"]])
    expect(glyph.guidelines.map { |g| [g.x, g.y, g.angle] })
      .to eq([[100.0, 0.0, 90.0], [0.0, 700.0, nil]])
    expect(glyph.images.first.file_name).to eq("bg.png")
    expect(glyph.images.first.color).to eq("1,0,0,1")
    expect(glyph.images.first.transformation.to_a)
      .to eq([2.0, 0.0, 0.0, 1.0, 5.0, 0.0])
  end

  it "handles empty and self-closing glyph elements" do
    empty = described_class.parse(%(<glyph name="empty"/>))
    expect(snapshot(empty)).to eq(snapshot(Fontisan::Ufo::Glyph.new(name: "empty")))

    paired = described_class.parse(%(<glyph name="rel"><outline/></glyph>))
    expect(paired.name).to eq("rel")
    expect(paired.contours).to be_empty
    expect(paired.components).to be_empty
  end

  it "reads single-quoted attributes and '>' inside quoted values" do
    glyph = described_class.parse(
      %(<glyph name='x>y' format='2'><advance width='321'/></glyph>),
    )
    expect(glyph.name).to eq("x>y")
    expect(glyph.width).to eq(321.0)
  end

  it "defaults point type to offcurve and keeps explicit empty types" do
    glyph = described_class.parse(
      %(<glyph name="p"><outline><contour><point x="1" y="2"/>\
      <point x="3" y="4" type="" smooth=""/></contour></outline></glyph>),
    )
    points = glyph.contours.first.points
    expect(points.map(&:type)).to eq(["offcurve", ""])
    expect(points.map(&:smooth)).to eq([false, false])
  end

  it "accepts unicode character data when hex attribute is absent" do
    glyph = described_class.parse(
      %(<glyph name="u"><unicode>0041</unicode><unicode hex="0042"/></glyph>),
    )
    expect(glyph.unicodes).to eq([0x41, 0x42])
  end

  it "reads CDATA, comments and entity references in text" do
    glyph = described_class.parse(
      %(<glyph name="t"><note><![CDATA[raw <tag> & stuff]]></note>\
      <lib><dict><key>k</key><string>a<!-- x -->b</string></dict></lib></glyph>),
    )
    expect(glyph.note).to eq("raw <tag> & stuff")
    expect(glyph.lib["k"]).to eq("ab")
  end

  it "skips unknown elements and keeps the first advance/image/lib" do
    glyph = described_class.parse(<<~XML)
      <glyph name="s">
        <foo><bar/></foo>
        <advance width="10"/>
        <advance width="99"/>
        <image fileName="first.png"/>
        <image fileName="second.png"/>
        <outline>
          <blah/>
          <contour>
            <junk>x</junk>
            <point x="5" y="6" type="line"/>
          </contour>
        </outline>
        <lib><dict><key>a</key><integer>1</integer></dict><dict><key>b</key><integer>2</integer></dict></lib>
        <lib><dict><key>c</key><integer>3</integer></dict></lib>
        <note>first</note>
        <note>second</note>
      </glyph>
    XML
    expect(glyph.width).to eq(10.0)
    expect(glyph.images.map(&:file_name)).to eq(["first.png"])
    expect(glyph.contours.first.points.size).to eq(1)
    expect(glyph.lib.data).to eq("a" => 1)
    expect(glyph.note).to eq("first")
  end

  it "ignores images that lack a fileName attribute" do
    glyph = described_class.parse(
      %(<glyph name="i"><image color="red"/><image fileName="x.png"/></glyph>),
    )
    expect(glyph.images).to be_empty
  end

  it "falls back to the DOM reader for nested note markup" do
    glyph = Fontisan::Ufo::Glyph.from_glif(
      %(<glyph name="n"><note>a<b>c</b>d</note></glyph>),
    )
    expect(glyph.note).to eq("acd")
  end

  it "falls back to the DOM reader for DOCTYPE declarations" do
    glyph = Fontisan::Ufo::Glyph.from_glif(
      %(<!DOCTYPE glyph>\n<glyph name="d"><advance width="3"/></glyph>),
    )
    expect([glyph.name, glyph.width]).to eq(["d", 3.0])
  end

  it "round-trips emitted fields through Glyph#to_glif and from_glif" do
    glyph = Fontisan::Ufo::Glyph.from_glif(xml)
    reparsed = Fontisan::Ufo::Glyph.from_glif(glyph.to_glif)
    before = snapshot(glyph).slice(:name, :width, :unicodes, :note, :lib,
                                   :contours, :components)
    after = snapshot(reparsed).slice(:name, :width, :unicodes, :note, :lib,
                                     :contours, :components)
    expect(after).to eq(before)
  end
end
