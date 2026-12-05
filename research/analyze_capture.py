#!/usr/bin/env python3
"""Analyse a BopPad capture made with `AVO BOP --native capture` under the Native Expression Profile (D18).

Input: TSV lines `arrival_ns<TAB>hex bytes`. Channels 1-4 = quadrants A-D; note-on = strike (velocity);
CC 20-23 = pressure / radius / initial radius / relative radius; pitch bend = the comparison stream (pressure by
default, `--pb radius` etc. when the capture used another source).

Prints a Markdown report: per stream counts, value range and resolution, update intervals, strike-onset latency,
steady-hold jitter, release behaviour, and whether pitch bend carries more than 7 bits.
Usage: python3 -I analyze_capture.py <capture.tsv> [--pb pressure|radius|initialRadius|relativeRadius]
"""
import math
import statistics
import sys

QUADS = "ABCD"
CC_STREAMS = {20: "pressure", 21: "radius", 22: "initialRadius", 23: "relativeRadius"}
STEADY_MIN_S = 1.0  # a touch held this long has a steady middle worth measuring jitter on


def parse(path):
    events = []
    with open(path, encoding="utf-8") as f:
        for line in f:
            parts = line.rstrip("\n").split("\t")
            if len(parts) != 2 or not parts[1]:
                continue
            events.append((int(parts[0]) / 1e9, [int(b, 16) for b in parts[1].split()]))
    events.sort(key=lambda e: e[0])
    return events


def classify(events, pb_source):
    """-> list of (t, quadrant, stream, value, raw) where value is 0-1 and raw the wire value."""
    out = []
    for t, b in events:
        kind, ch = b[0] & 0xF0, b[0] & 0x0F
        if ch > 3:
            continue
        if kind == 0x90 and b[2] > 0:
            out.append((t, ch, "noteon", b[2] / 127, b[2]))
        elif kind == 0x80 or kind == 0x90:
            out.append((t, ch, "noteoff", 0.0, 0))
        elif kind == 0xB0 and b[1] in CC_STREAMS:
            out.append((t, ch, CC_STREAMS[b[1]], b[2] / 127, b[2]))
        elif kind == 0xE0:
            raw = b[1] | (b[2] << 7)
            out.append((t, ch, "pb:" + pb_source, raw / 16383, raw))
    return out


def pct(values, p):
    if not values:
        return float("nan")
    s = sorted(values)
    return s[min(len(s) - 1, int(round(p / 100 * (len(s) - 1))))]


def ms(x):
    return "—" if x != x else f"{x * 1000:.1f}"


def touches(msgs, q):
    """Note-on → note-off spans of one quadrant, with every message inside."""
    spans, cur = [], None
    for m in msgs:
        if m[1] != q:
            continue
        if m[2] == "noteon":
            if cur:
                spans.append(cur)
            cur = {"on": m[0], "vel": m[4], "msgs": [], "pre": None}
        elif m[2] == "noteoff" and cur:
            cur["off"] = m[0]
            spans.append(cur)
            cur = None
        elif cur:
            cur["msgs"].append(m)
    return [s for s in spans if "off" in s]


def stream_table(msgs):
    print("## Streams per quadrant\n")
    print("| quad | stream | msgs | distinct | min | max | interval median ms | p95 ms | steps ≤1 LSB % |")
    print("|---|---|---|---|---|---|---|---|---|")
    for q in range(4):
        names = sorted({m[2] for m in msgs if m[1] == q and m[2] != "noteoff"})
        for name in names:
            vals = [m for m in msgs if m[1] == q and m[2] == name]
            raws = [m[4] for m in vals]
            gaps = [b[0] - a[0] for a, b in zip(vals, vals[1:]) if b[0] - a[0] < 0.1]   # inside a gesture
            steps = [abs(b - a) for a, b in zip(raws, raws[1:])]
            lsb = 128 if name.startswith("pb:") else 1
            small = 100 * sum(1 for s in steps if s <= lsb) / len(steps) if steps else float("nan")
            print(f"| {QUADS[q]} | {name} | {len(vals)} | {len(set(raws))} | {min(raws)} | {max(raws)} | "
                  f"{ms(statistics.median(gaps)) if gaps else '—'} | {ms(pct(gaps, 95))} | {small:.0f} |")
    print()


def pitch_bend_resolution(msgs, pb_name):
    print("## Pitch Bend vs CC resolution\n")
    pbs = [m for m in msgs if m[2] == pb_name]
    if not pbs:
        print("No pitch bend in this capture.\n")
        return
    raws = [m[4] for m in pbs]
    distinct = sorted(set(raws))
    lsbs = {r & 0x7F for r in raws}
    on_7bit_grid = sum(1 for r in distinct if r == round(round(r * 127 / 16383) * 16383 / 127))
    print(f"- {len(pbs)} messages, {len(distinct)} distinct 14-bit values "
          f"(log2 = {math.log2(len(distinct)):.1f} bits used), {len(lsbs)} distinct LSB values")
    print(f"- {on_7bit_grid}/{len(distinct)} distinct values sit exactly on the 7-bit grid (v·16383/127)")
    cc_name = pb_name.split(":")[1]
    pairs = []
    for q in range(4):
        cc = [m for m in msgs if m[1] == q and m[2] == cc_name]
        pb = [m for m in msgs if m[1] == q and m[2] == pb_name]
        j = 0
        for t, _, _, _, raw in pb:   # nearest CC of the same source within 2 ms
            while j + 1 < len(cc) and cc[j + 1][0] <= t:
                j += 1
            if cc and abs(cc[j][0] - t) < 0.002:
                pairs.append((raw, cc[j][4], t - cc[j][0]))
    if pairs:
        cc_distinct = len({p[1] for p in pairs})
        print(f"- {len(pairs)} PB messages paired with a CC within 2 ms; median PB−CC time "
              f"{statistics.median(p[2] for p in pairs) * 1000:.2f} ms; distinct values while paired: "
              f"PB {len({p[0] for p in pairs})} vs CC {cc_distinct}")
        extra = sum(1 for k in {p[1] for p in pairs} if len({p[0] for p in pairs if p[1] == k}) > 1)
        print(f"- CC values for which PB shows more than one 14-bit value: {extra} of {cc_distinct} "
              "(0 = Pitch Bend is the 7-bit sensor value scaled up)")
    print()


def onsets(msgs):
    print("## Strike onset (after the note-on)\n")
    print("| quad | strikes | vel min–max | first pressure ms (median / p95) | first radius ms | "
          "initial radius before note-on % | duration median ms |")
    print("|---|---|---|---|---|---|---|")
    for q in range(4):
        spans = touches(msgs, q)
        if not spans:
            continue
        first = {}
        for name in ("pressure", "radius"):
            first[name] = [next((m[0] - s["on"] for m in s["msgs"] if m[2] == name), float("nan")) for s in spans]
        ir_before = 0
        for s in spans:
            pre = [m for m in msgs if m[1] == q and m[2] == "initialRadius" and s["on"] - 0.02 <= m[0] <= s["on"]]
            ir_before += bool(pre)
        clean = {k: [x for x in v if x == x] for k, v in first.items()}
        vels = [s["vel"] for s in spans]
        print(f"| {QUADS[q]} | {len(spans)} | {min(vels)}–{max(vels)} | "
              f"{ms(statistics.median(clean['pressure'])) if clean['pressure'] else '—'} / {ms(pct(clean['pressure'], 95))} | "
              f"{ms(statistics.median(clean['radius'])) if clean['radius'] else '—'} | "
              f"{100 * ir_before / len(spans):.0f} | {ms(statistics.median(s['off'] - s['on'] for s in spans))} |")
    print()


def steady(msgs):
    print("## Steady hold jitter (touches ≥ 1 s, middle half)\n")
    print("| quad | touches | pressure mean | pressure std (LSB) | p-p (LSB) | radius std (LSB) | radius p-p (LSB) |")
    print("|---|---|---|---|---|---|---|")
    for q in range(4):
        rows = []
        for s in touches(msgs, q):
            if s["off"] - s["on"] < STEADY_MIN_S:
                continue
            lo, hi = s["on"] + (s["off"] - s["on"]) * 0.25, s["on"] + (s["off"] - s["on"]) * 0.75
            p = [m[4] for m in s["msgs"] if m[2] == "pressure" and lo <= m[0] <= hi]
            r = [m[4] for m in s["msgs"] if m[2] == "radius" and lo <= m[0] <= hi]
            if len(p) > 3:
                rows.append((statistics.mean(p), statistics.pstdev(p), max(p) - min(p),
                             statistics.pstdev(r) if len(r) > 3 else float("nan"), max(r) - min(r) if r else 0))
        if rows:
            col = lambda i: statistics.median(x[i] for x in rows)
            print(f"| {QUADS[q]} | {len(rows)} | {col(0):.0f} | {col(1):.2f} | {col(2):.0f} | {col(3):.2f} | {col(4):.0f} |")
    print()


def releases(msgs):
    print("## Release\n")
    print("| quad | touches | last pressure>0 → note-off ms (median) | pressure sent after note-off % | "
          "last pressure value before off (median) |")
    print("|---|---|---|---|---|")
    for q in range(4):
        spans = touches(msgs, q)
        rows, after = [], 0
        for s in spans:
            live = [m for m in s["msgs"] if m[2] == "pressure" and m[4] > 0]
            if live:
                rows.append((s["off"] - live[-1][0], live[-1][4]))
            nxt = [m for m in msgs if m[1] == q and m[2] == "pressure" and s["off"] < m[0] <= s["off"] + 0.05]
            after += bool(nxt)
        if rows:
            print(f"| {QUADS[q]} | {len(spans)} | {ms(statistics.median(r[0] for r in rows))} | "
                  f"{100 * after / len(spans):.0f} | {statistics.median(r[1] for r in rows):.0f} |")
    print()


def crosstalk(msgs):
    ons = [m for m in msgs if m[2] == "noteon"]
    near = sum(1 for a, b in zip(ons, ons[1:]) if b[1] != a[1] and b[0] - a[0] < 0.02)
    print(f"## Crosstalk\n\n- {near} of {len(ons)} strikes followed within 20 ms by a strike on another quadrant\n")


def example(msgs, n=2):
    print("## First messages of the hardest strikes\n")
    for q in range(4):
        spans = sorted(touches(msgs, q), key=lambda s: -s["vel"])[:n]
        for s in spans:
            seq = " · ".join(f"{(m[0] - s['on']) * 1000:.1f}ms {m[2]}={m[4]}" for m in s["msgs"][:12])
            print(f"- {QUADS[q]} vel {s['vel']}: {seq}")
    print()


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(2)
    pb = sys.argv[sys.argv.index("--pb") + 1] if "--pb" in sys.argv else "pressure"
    msgs = classify(parse(sys.argv[1]), pb)
    if not msgs:
        print("No quadrant messages in the capture.")
        sys.exit(1)
    span = msgs[-1][0] - msgs[0][0]
    print(f"# BopPad capture {sys.argv[1].split('/')[-1]}\n\n{len(msgs)} messages over {span:.1f} s, "
          f"pitch bend = {pb}\n")
    stream_table(msgs)
    pitch_bend_resolution(msgs, "pb:" + pb)
    onsets(msgs)
    steady(msgs)
    releases(msgs)
    crosstalk(msgs)
    example(msgs)


if __name__ == "__main__":
    main()
