#!/usr/bin/env node
// fontkit side of benchmark/competitor_matrix.rb.
// Requires the `fontkit` package to be resolvable by Node (NODE_PATH or a
// local node_modules directory).
const fs = require("fs");
const path = require("path");
const fontkit = require("fontkit");

const root = path.resolve(process.argv[2]);
const outDir = path.resolve(process.argv[3]);
fs.mkdirSync(outDir, { recursive: true });

const fonts = {
  ttf: "source-sans-3-regular-ttf/SourceSans3-Regular.ttf",
  otf: "source-sans-3-regular-otf/SourceSans3-Regular.otf",
  vf: "source-sans-3-vf-upright-ttf/SourceSans3VF-Upright.ttf",
  noto: "noto-sans-hinted-regular/NotoSans-Regular.ttf",
  woff2: "source-sans-3-regular-ttf-woff2/SourceSans3-Regular.ttf.woff2",
};
const text = "The quick brown fox jumps over the lazy dog 0123456789";

const pathFor = (key) => path.join(root, "fonts", fonts[key]);
const timed = (fn) => {
  const start = process.hrtime.bigint();
  const result = fn();
  return [Number(process.hrtime.bigint() - start) / 1e9, result];
};

const ops = {};
const checks = {};

let [t, metadata] = timed(() => {
  const rows = [];
  for (const key of ["ttf", "otf", "vf", "noto"]) {
    const font = fontkit.openSync(pathFor(key));
    rows.push([font.familyName, font["OS/2"].usWeightClass]);
  }
  return rows;
});
ops.parse_metadata = t;
checks.metadata = metadata;

[t, checks.subset_file] = timed(() => {
  const file = path.join(outDir, "fontkit-subset.ttf");
  const font = fontkit.openSync(pathFor("ttf"));
  const subset = font.createSubset();
  for (const ch of new Set(text)) {
    const glyph = font.glyphForCodePoint(ch.codePointAt(0));
    if (glyph && glyph.id !== 0) subset.includeGlyph(glyph);
  }
  fs.writeFileSync(file, Buffer.from(subset.encode()));
  return file;
});
ops.subset_text = t;

[t, checks.woff2_decode_ok] = timed(() => {
  const font = fontkit.openSync(pathFor("woff2"));
  return font.numGlyphs > 0 && font.characterSet.length > 0;
});
ops.woff2_decode = t;

console.log(JSON.stringify({ ops, checks }));
