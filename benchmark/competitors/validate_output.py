#!/usr/bin/env python3
"""Validate competitor benchmark outputs with fontTools (independent parser)."""
import json
import sys

from fontTools.ttLib import TTFont

kind = sys.argv[1]
path = sys.argv[2]
text = sys.argv[3] if len(sys.argv) > 3 else ""

out = {"kind": kind, "path": path, "valid": False}
try:
    font = TTFont(path)
    out["valid"] = True
    out["bytes"] = None
    try:
        with open(path, "rb") as fh:
            out["bytes"] = len(fh.read())
    except OSError:
        pass
    out["tables"] = sorted(t for t in font.keys() if t != "GlyphOrder")
    if "maxp" in font:
        out["glyphs"] = font["maxp"].numGlyphs
    if "OS/2" in font:
        out["weight"] = font["OS/2"].usWeightClass
    if "fvar" in font:
        out["has_fvar"] = True
    else:
        out["has_fvar"] = False
    if kind == "subset":
        out["has_cmap"] = "cmap" in font
        if out["has_cmap"] and text:
            cmap = font.getBestCmap() or {}
            out["covers_text"] = all(ord(ch) in cmap for ch in set(text))
        else:
            out["covers_text"] = False
    font.close()
except Exception as exc:  # noqa: BLE001
    out["error"] = f"{type(exc).__name__}: {exc}"

print(json.dumps(out))
