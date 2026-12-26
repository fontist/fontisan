#!/usr/bin/env python3
"""fontTools side of benchmark/competitor_matrix.rb."""
import json
import os
import sys
import time
from fontTools.ttLib import TTFont
from fontTools import subset as ft_subset
from fontTools.varLib import instancer

ROOT = os.path.abspath(sys.argv[1])
OUT = os.path.abspath(sys.argv[2])
os.makedirs(OUT, exist_ok=True)

FONTS = {
    "ttf": "source-sans-3-regular-ttf/SourceSans3-Regular.ttf",
    "otf": "source-sans-3-regular-otf/SourceSans3-Regular.otf",
    "vf": "source-sans-3-vf-upright-ttf/SourceSans3VF-Upright.ttf",
    "noto": "noto-sans-hinted-regular/NotoSans-Regular.ttf",
    "woff2": "source-sans-3-regular-ttf-woff2/SourceSans3-Regular.ttf.woff2",
}
TEXT = "The quick brown fox jumps over the lazy dog 0123456789"


def path(key):
    return os.path.join(ROOT, "fonts", FONTS[key])


def timed(fn):
    start = time.perf_counter()
    result = fn()
    return time.perf_counter() - start, result


def metadata():
    rows = []
    for key in ("ttf", "otf", "vf", "noto"):
        font = TTFont(path(key), lazy=True)
        rows.append([font["name"].getDebugName(1), font["OS/2"].usWeightClass])
        font.close()
    return rows


def subset():
    out = os.path.join(OUT, "fonttools-subset.ttf")
    font = TTFont(path("ttf"))
    options = ft_subset.Options()
    subsetter = ft_subset.Subsetter(options=options)
    subsetter.populate(text=TEXT)
    subsetter.subset(font)
    font.save(out)
    font.close()
    return out


def instance():
    out = os.path.join(OUT, "fonttools-instance.ttf")
    font = TTFont(path("vf"))
    instancer.instantiateVariableFont(font, {"wght": 700}, inplace=True)
    font.save(out)
    font.close()
    return out


def woff2_decode():
    font = TTFont(path("woff2"))
    for tag in list(font.keys()):
        font[tag]
    tables = len(font.keys())
    font.close()
    return tables


def woff2_encode():
    out = os.path.join(OUT, "fonttools-encode.woff2")
    font = TTFont(path("ttf"))
    font.flavor = "woff2"
    font.save(out)
    font.close()
    return out


ops = {}
checks = {}

t, checks["metadata"] = timed(metadata)
ops["parse_metadata"] = t

t, out = timed(subset)
ops["subset_text"] = t
checks["subset_file"] = out

t, out = timed(instance)
ops["vf_instance"] = t
checks["vf_file"] = out

t, checks["woff2_decode_tables"] = timed(woff2_decode)
ops["woff2_decode"] = t

t, out = timed(woff2_encode)
ops["woff2_encode"] = t
checks["woff2_encode_file"] = out

print(json.dumps({"ops": ops, "checks": checks}))
