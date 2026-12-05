#!/usr/bin/env python3
"""Structure checks of the generated patchers (m4l/device/*.maxpat and the .amxd containers). Prints failures and one
summary line; exit status 1 on failure. Run after m4l/build_device.py."""
import json
import os
import re
import struct
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEV = os.path.join(ROOT, "m4l", "device")
failures, passes = [], [0]


def check(ok, label):
    if ok:
        passes[0] += 1
    else:
        failures.append(label)
        print("FAIL", label)


def boxes_of(patcher):
    return {b["box"]["id"]: b["box"] for b in patcher["boxes"]}


def check_lines(patcher, where):
    boxes = boxes_of(patcher)
    for ln in patcher["lines"]:
        (src, out), (dst, inl) = ln["patchline"]["source"], ln["patchline"]["destination"]
        ok = src in boxes and dst in boxes
        check(ok, f"{where}: line {src}->{dst} joins existing boxes")
        if ok:
            check(out < boxes[src].get("numoutlets", 0), f"{where}: {boxes[src].get('text', src)} has outlet {out}")
            check(inl < boxes[dst].get("numinlets", 1), f"{where}: {boxes[dst].get('text', dst)} has inlet {inl}")
    for b in boxes.values():
        if "patcher" in b:
            check_lines(b["patcher"], where + "/" + b.get("text", "sub"))


def params(patcher):
    found = []
    for b in patcher["boxes"]:
        box = b["box"]
        attrs = box.get("saved_attribute_attributes", {}).get("valueof")
        if box.get("parameter_enable") and attrs:
            found.append((box.get("varname"), attrs["parameter_longname"], attrs))
        if "patcher" in box:
            found += params(box["patcher"])
    return found


def load(name):
    with open(os.path.join(DEV, name + ".maxpat"), encoding="utf-8") as f:
        pat = json.load(f)["patcher"]
    with open(os.path.join(DEV, name + ".amxd"), "rb") as f:
        raw = f.read()
    check(raw[:4] == b"ampf" and raw[8:12] == b"mmmm", f"{name}.amxd is a MIDI Effect container")
    size = struct.unpack("<I", raw[28:32])[0]
    check(json.loads(raw[32:32 + size])["patcher"]["boxes"] == pat["boxes"], f"{name}.amxd holds the same patcher")
    return pat


def scripts_exist(patcher, where):
    for b in patcher["boxes"]:
        box = b["box"]
        script = box.get("filename") if box["maxclass"] == "jsui" else None
        m = re.match(r"js (\S+)", box.get("text", "")) if box["maxclass"] == "newobj" else None
        for name in filter(None, [script, m.group(1) if m else None]):
            check(os.path.exists(os.path.join(DEV, name)), f"{where}: script {name} generated")
        if "patcher" in box:
            scripts_exist(box["patcher"], where)


def zorder(patcher, where):
    classes = [b["box"]["maxclass"] for b in patcher["boxes"]]
    if "textedit" in classes:
        check(classes.index("textedit") == 0, f"{where}: textedit is drawn on top (first box)")
    if "panel" in classes:
        first_panel = classes.index("panel")
        check(all(c == "panel" for c in classes[first_panel:]), f"{where}: panels are last (drawn underneath)")


def main_device():
    pat = load("AVO BOP")
    check_lines(pat, "AVO BOP")
    scripts_exist(pat, "AVO BOP")
    zorder(pat, "AVO BOP")
    found = params(pat)
    longs = [p[1] for p in found]
    check(len(longs) == len(set(longs)), "parameter long names are unique")
    check(len(found) == 29, f"28 automatable parameters + the State blob ({len(found)} found)")
    blob = [p for p in found if p[0] == "State"]
    check(len(blob) == 1 and blob[0][2]["parameter_type"] == 3 and blob[0][2]["parameter_invisible"] == 1,
          "State is a hidden blob parameter")
    shorts = [p[2]["parameter_shortname"] for p in found]
    check(all(len(s) <= 12 for s in shorts), "short names fit Live's 12 characters")
    texts = [b["box"].get("text", "") for b in pat["boxes"]]
    proute = [t for t in texts if t.startswith("route midi split")][0]
    with open(os.path.join(ROOT, "m4l", "js", "panel.js"), encoding="utf-8") as f:
        panel_src = f.read()
    for word in proute.split()[1:]:
        check(f'"{word}"' in panel_src, f"panel sends '{word}' (route outlet in use)")
    sroute = [t for t in texts if t.startswith("route inst0 ")][0].split()[1:]
    for word in sroute:
        check(any(t == f"prepend param {word}" for t in texts), f"parameter {word} echoes back to the panel")
    check(any(t.startswith("delay ") for t in texts) and texts.count("gate 1") == 2, "MIDI and SPLIT outputs pass a load gate")
    check(pat["devicewidth"] == 760.0 and pat["openinpresentation"] == 1, "device opens in presentation, 760 wide")


def out_device():
    pat = load("AVO BOP Out")
    check_lines(pat, "AVO BOP Out")
    scripts_exist(pat, "AVO BOP Out")
    texts = [b["box"].get("text", "") for b in pat["boxes"]]
    check("r avobop.out" in texts and "s avobop.hello" in texts, "Out helper listens on avobop.out and says hello")
    names = [p[1] for p in params(pat)]
    check(names == ["AVO BOP Out Channel"], "Out helper has exactly one parameter")


main_device()
out_device()
if failures:
    print(f"patcher: {len(failures)} FAILED, {passes[0]} passed")
    sys.exit(1)
print(f"patcher: ALL PASS ({passes[0]})")
