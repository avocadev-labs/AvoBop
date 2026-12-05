#!/usr/bin/env python3
"""build_params.py — writes shared/params/rytm_params.json, the Analog Rytm MKII modulation-destination database.

Sources (docs/RESEARCH.md §2): User Manual OS 1.72 appendix C (CC / NRPN numbers) and appendix D (machines per track);
machine slot orders from the measured OS 1.73 table in the Rytm.app (RytmSamplerParams.swift). Never add a parameter
here that is not in one of those sources.

Excluded on purpose: CC 15 (machine id) and CC 105 (LFO destination index) — modulating them swaps machines or LFO
targets; CC 92–94 (scene / solo / mute), the C.1 trig switches (CC 11–14) and C.2 (euclid settings) are switches, not
modulation targets. The C.1 trig values Note/Velocity/Length (CC 3–5, NRPN MSB 3) are included as the TRIG section.
"""
import json
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "shared", "params", "rytm_params.json")
DB_VERSION = 1

FILTER_MODES = ["LP2", "LP1", "BP", "HP1", "HP2", "BS", "PK"]
LFO_WAVES = ["TRI", "SIN", "SQR", "SAW", "EXP", "RMP", "RND"]
LFO_MODES = ["FRE", "TRG", "HLD", "ONE", "HLF"]

# (id, display name, short label, category, cc, nrpn lsb, range, options)  — scope "track", NRPN MSB 1 (manual C.3, C.5, C.6)
TRACK = [
    ("sample.tune", "Sample Tune", "TUN", "Sample", 24, 8, (40, 88), None),
    ("sample.fine", "Sample Fine Tune", "FIN", "Sample", 25, 9, (0, 127), None),
    ("sample.bitreduction", "Sample Bit Reduction", "BR", "Sample", 26, 10, (0, 127), None),
    ("sample.slot", "Sample Slot", "SMP", "Sample", 27, 11, (0, 127), None),
    ("sample.start", "Sample Start", "STA", "Sample", 28, 12, (0, 120), None),
    ("sample.end", "Sample End", "END", "Sample", 29, 13, (0, 120), None),
    ("sample.loop", "Sample Loop", "LOP", "Sample", 30, 14, (0, 1), ["OFF", "ON"]),
    ("sample.level", "Sample Level", "LEV", "Sample", 31, 15, (0, 127), None),
    ("filter.attack", "Filter Attack", "ATK", "Filter", 70, 16, (0, 127), None),
    ("filter.decay", "Filter Decay", "DEC", "Filter", 71, 17, (0, 127), None),
    ("filter.sustain", "Filter Sustain", "SUS", "Filter", 72, 18, (0, 127), None),
    ("filter.release", "Filter Release", "REL", "Filter", 73, 19, (0, 127), None),
    ("filter.cutoff", "Filter Cutoff", "FRQ", "Filter", 74, 20, (0, 127), None),
    ("filter.resonance", "Filter Resonance", "RES", "Filter", 75, 21, (0, 127), None),
    ("filter.mode", "Filter Mode", "TYP", "Filter", 76, 22, (0, 6), FILTER_MODES),
    ("filter.envdepth", "Filter Env Depth", "ENV", "Filter", 77, 23, (0, 127), None),
    ("amp.attack", "Amp Attack", "ATK", "Amp", 78, 24, (0, 127), None),
    ("amp.hold", "Amp Hold", "HLD", "Amp", 79, 25, (0, 127), None),
    ("amp.decay", "Amp Decay", "DEC", "Amp", 80, 26, (0, 127), None),
    ("amp.overdrive", "Overdrive", "OVR", "Amp", 81, 27, (0, 127), None),
    ("amp.delaysend", "Delay Send", "DEL", "FX Send", 82, 28, (0, 127), None),
    ("amp.reverbsend", "Reverb Send", "REV", "FX Send", 83, 29, (0, 127), None),
    ("amp.pan", "Pan", "PAN", "Amp", 10, 30, (0, 127), None),
    ("amp.volume", "Amp Volume", "VOL", "Amp", 7, 31, (0, 127), None),
    ("lfo.speed", "LFO Speed", "SPD", "LFO", 102, 32, (0, 127), None),
    ("lfo.multiplier", "LFO Multiplier", "MUL", "LFO", 103, 33, (0, 23), None),
    ("lfo.fade", "LFO Fade In/Out", "FAD", "LFO", 104, 34, (0, 127), None),
    ("lfo.waveform", "LFO Waveform", "WAV", "LFO", 106, 36, (0, 6), LFO_WAVES),
    ("lfo.startphase", "LFO Start Phase", "SPH", "LFO", 107, 37, (0, 127), None),
    ("lfo.trigmode", "LFO Trig Mode", "MOD", "LFO", 108, 38, (0, 4), LFO_MODES),
    ("track.level", "Track Level", "LVL", "Track", 95, 100, (0, 127), None),
]

# (id, name, short, category, cc, nrpn lsb) — scope "fx": FX track channel, NRPN MSB 2 (manual C.7)
FX = [
    ("fx.delay.time", "Delay Time", "TIM", "FX Delay", 16, 0), ("fx.delay.pingpong", "Delay Ping-Pong", "PNG", "FX Delay", 17, 1),
    ("fx.delay.width", "Delay Stereo Width", "WID", "FX Delay", 18, 2), ("fx.delay.feedback", "Delay Feedback", "FDB", "FX Delay", 19, 3),
    ("fx.delay.hpf", "Delay Highpass", "HPF", "FX Delay", 20, 4), ("fx.delay.lpf", "Delay Lowpass", "LPF", "FX Delay", 21, 5),
    ("fx.delay.revsend", "Delay > Reverb", "REV", "FX Delay", 22, 6), ("fx.delay.mix", "Delay Mix Volume", "VOL", "FX Delay", 23, 7),
    ("fx.reverb.predelay", "Reverb Predelay", "PRE", "FX Reverb", 24, 8), ("fx.reverb.decay", "Reverb Decay", "DEC", "FX Reverb", 25, 9),
    ("fx.reverb.shelffreq", "Reverb Shelving Freq", "FRQ", "FX Reverb", 26, 10), ("fx.reverb.shelfgain", "Reverb Shelving Gain", "GAI", "FX Reverb", 27, 11),
    ("fx.reverb.hpf", "Reverb Highpass", "HPF", "FX Reverb", 28, 12), ("fx.reverb.lpf", "Reverb Lowpass", "LPF", "FX Reverb", 29, 13),
    ("fx.reverb.mix", "Reverb Mix Volume", "VOL", "FX Reverb", 31, 15),
    ("fx.dist.amount", "Distortion Amount", "DIS", "FX Dist", 70, 16), ("fx.dist.symmetry", "Distortion Symmetry", "SYM", "FX Dist", 71, 17),
    ("fx.delay.overdrive", "Delay Overdrive", "DOV", "FX Dist", 72, 18),
    ("fx.comp.threshold", "Comp Threshold", "THR", "FX Comp", 78, 24), ("fx.comp.attack", "Comp Attack", "ATK", "FX Comp", 79, 25),
    ("fx.comp.release", "Comp Release", "REL", "FX Comp", 80, 26), ("fx.comp.makeup", "Comp Makeup Gain", "MUP", "FX Comp", 81, 27),
    ("fx.comp.ratio", "Comp Ratio", "RAT", "FX Comp", 82, 28), ("fx.comp.sceq", "Comp Sidechain EQ", "SEQ", "FX Comp", 83, 29),
    ("fx.comp.mix", "Comp Dry/Wet", "MIX", "FX Comp", 84, 30), ("fx.comp.volume", "Comp Output Volume", "VOL", "FX Comp", 85, 31),
]

# (id, name, short, cc, nrpn lsb) — scope "track", NRPN MSB 3 (manual C.1, checked in the OS 1.74 manual 2026-11-05)
TRIG = [
    ("trig.note", "Trig Note", "NOT", 3, 0), ("trig.velocity", "Trig Velocity", "VEL", 4, 1),
    ("trig.length", "Trig Length", "LEN", 5, 2),
]

PERF_CCS = [35, 36, 37, 39, 40, 41, 42, 43, 44, 45, 46, 47]  # manual C.4 (CC 38 is skipped there)

# Machine slot labels in CC 16–23 order: {machine: [(order, label, fine, verified), ...]} (Rytm.app, measured OS 1.73)
L, T, D = (0, "LEV", False, True), (1, "TUN", False, True), (2, "DEC", False, True)
TF = (1, "TUN", True, True)  # fine tune on FW 1.70+ machines: 14-bit, NRPN only


def s(order, label, fine=False, verified=True):
    return (order, label, fine, verified)


MACHINES = {
    "BD HARD": [L, T, D, s(3, "HLD"), s(4, "SWT"), s(5, "SNP"), s(6, "WAV"), s(7, "TIC")],
    "BD CLASSIC": [L, T, D, s(3, "HLD"), s(4, "SWT"), s(5, "SWD"), s(6, "WAV"), s(7, "TRA")],
    "BD FM": [L, T, D, s(3, "FMA"), s(4, "SWT"), s(5, "FMS"), s(6, "FMD"), s(7, "FMT")],
    "BD PLASTIC": [L, T, D, s(3, "TYP", verified=False), s(4, "MOD", verified=False), s(5, "SWT", verified=False),
                   s(6, "SWD", verified=False), s(7, "TIC", verified=False)],
    "BD SILKY": [L, T, D, s(5, "HLD"), s(4, "SWT"), s(3, "SWD"), s(7, "DUS"), s(6, "CLK")],
    "BD SHARP": [L, T, D, s(5, "HLD"), s(4, "SWT"), s(3, "SWD"), s(7, "WAV"), s(6, "TIC")],
    "BD ACOUSTIC": [L, TF, D, s(5, "HLD"), s(4, "SWT"), s(3, "SWD"), s(7, "WAV"), s(6, "IMP")],
    "SD HARD": [L, T, D, s(3, "SWD"), s(4, "TIC"), s(5, "NOD"), s(6, "NOL"), s(7, "SWT")],
    "SD CLASSIC": [L, T, D, s(3, "DET"), s(4, "SNP"), s(5, "NOD"), s(6, "NOL"), s(7, "BAL")],
    "SD FM": [L, T, D, s(3, "FMT"), s(4, "FMD"), s(5, "NOD"), s(6, "NOL"), s(7, "FMA")],
    "SD NATURAL": [L, T, s(2, "BDY"), s(3, "DEC"), s(5, "BAL"), s(4, "LPF"), s(7, "HPF"), s(6, "RES")],
    "SD ACOUSTIC": [L, TF, s(2, "BDY"), s(3, "NOD"), s(5, "NOL"), s(4, "HLD"), s(7, "SWD"), s(6, "IMP")],
    "RS HARD": [L, T, D, s(3, "SWD"), s(4, "TIC"), s(5, "NOL"), s(6, "SYN"), s(7, "SWT")],
    "RS CLASSIC": [L, s(1, "T1"), D, s(3, "BAL"), s(4, "T2"), s(5, "SYM"), s(6, "NOL"), s(7, "TIC")],
    "CP CLASSIC": [L, s(1, "TON"), s(2, "NOD"), s(3, "NUM"), s(4, "RAT"), s(5, "NOL"), s(6, "RND"), s(7, "CPD")],
    "SY DUAL VCO": [L, T, s(2, "DEC1"), s(4, "DET"), s(6, "DEC2"), s(3, "BAL"), s(7, "BND"), s(5, "CFG")],
    "SY CHIP": [L, TF, s(2, "DCY"), s(5, "OF2"), s(6, "OF3"), s(7, "OF4"), s(3, "WAV"), s(4, "SPD")],
    "SY RAW": [L, TF, s(2, "DCY"), s(4, "DET", fine=True), s(3, "NOL"), s(5, "WAV1"), s(6, "WAV2"), s(7, "BAL")],
    "BT CLASSIC": [L, T, D, s(4, "NOL"), s(5, "SNP"), s(3, "SWD")],
    "XT CLASSIC": [L, T, D, s(3, "SWD"), s(4, "SWT"), s(5, "NOD"), s(6, "NOL"), s(7, "TON")],
    "CH CLASSIC": [L, T, D, s(3, "COL")],
    "CH METALLIC": [L, T, D],
    "OH CLASSIC": [L, T, D, s(3, "COL")],
    "OH METALLIC": [L, T, D],
    "HH BASIC": [L, T, D, s(3, "TON"), s(4, "TRD"), s(5, "RST")],
    "HH LAB": [L, s(1, "OSC1", fine=True), D, s(3, "OSC2", fine=True), s(4, "OSC3", fine=True), s(5, "OSC4", fine=True),
               s(6, "OSC5", fine=True), s(7, "OSC6", fine=True)],
    "CY CLASSIC": [L, T, D, s(3, "COL"), s(4, "TON")],
    "CY METALLIC": [L, T, D, s(3, "TON"), s(4, "TRD")],
    "CY RIDE": [L, T, D, s(4, "TYP"), s(3, "HIT"), s(5, "C1"), s(6, "C2"), s(7, "C3")],
    "CB CLASSIC": [L, T, D, s(3, "DET"), s(4, "PW1"), s(5, "PW2")],
    "CB METALLIC": [L, T, D, s(3, "DET"), s(4, "PW1"), s(5, "PW2")],
    "UT NOISE": [L, s(1, "LPF"), D, s(6, "HPF"), s(5, "LPQ"), s(7, "ATK"), s(4, "SWT"), s(3, "SWD")],
    "UT IMPULSE": [L, s(1, "ATK"), D, s(3, "POL")],
    "DISABLE": [],
}

ALL_TRACKS = ["UT NOISE", "UT IMPULSE", "DISABLE"]


def machines_of(*families):
    return [m for m in MACHINES if m.split()[0] in families] + ALL_TRACKS


TRACK_MACHINES = {  # manual appendix D; DISABLE and the UT machines fit every track
    **{t: machines_of("BD", "SD", "RS", "CP", "SY") for t in ("BD", "SD", "RS", "CP")},
    "BT": machines_of("BT"),
    **{t: machines_of("XT") for t in ("LT", "MT", "HT")},
    **{t: machines_of("CH", "OH", "HH") for t in ("CH", "OH")},
    **{t: machines_of("CY", "CB") for t in ("CY", "CB")},
}


def cc_param(pid, name, short, category, scope, cc, msb, lsb, rng, options=None):
    p = {"id": pid, "name": name, "short": short, "category": category, "scope": scope,
         "encoding": {"type": "cc", "cc": cc, "nrpn": [msb, lsb]}, "range": list(rng), "verified": True}
    if options:
        p["options"] = options
    return p


def synth_params():
    """Synth 1–8 = CC 16+n; the label (and 14-bit NRPN for fine slots) depends on the loaded machine."""
    out = []
    for n in range(8):
        labels = {}
        for machine, slots in MACHINES.items():
            for order, label, fine, verified in slots:
                if order == n:
                    labels[machine] = {"label": label, "fine": fine, "verified": verified}
        p = cc_param(f"synth.{n + 1}", f"Synth {n + 1}", f"SY{n + 1}", "Synth", "track", 16 + n, 1, n, (0, 127))
        p["machines"] = labels
        out.append(p)
    return out


def build():
    params = [cc_param(i, n, sh, "Trig", "track", cc, 3, l, (0, 127)) for i, n, sh, cc, l in TRIG]
    params += synth_params()
    params += [cc_param(i, n, sh, c, "track", cc, 1, l, r, o) for i, n, sh, c, cc, l, r, o in TRACK]
    lfo_depth = cc_param("lfo.depth", "LFO Depth", "DEP", "LFO", "track", 109, 1, 39, (0, 16383))
    lfo_depth["encoding"] = {"type": "cc14", "cc": 109, "ccLsb": 118, "nrpn": [1, 39]}
    params.append(lfo_depth)
    params += [cc_param(i, n, sh, c, "fx", cc, 2, l, (0, 127)) for i, n, sh, c, cc, l in FX]
    params += [cc_param(f"perf.{k + 1}", f"Performance {k + 1}", f"PF{k + 1}", "Performance", "perf", cc, 0, k, (0, 127))
               for k, cc in enumerate(PERF_CCS)]
    ids = [p["id"] for p in params]
    assert len(ids) == len(set(ids)), "duplicate parameter id"
    return {
        "version": DB_VERSION,
        "device": "Elektron Analog Rytm MKII",
        "firmware": "OS 1.73 (manual OS 1.72)",
        "sources": ["Analog Rytm MKII User Manual OS 1.72, appendix C and D",
                    "Rytm.app measured machine table (RytmSamplerParams.swift), 2026-10-31"],
        "scopes": {"track": "the instrument's track channel", "fx": "the FX track channel",
                   "perf": "the PERF channel"},
        "trackMachines": TRACK_MACHINES,
        "params": params,
    }


if __name__ == "__main__":
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w") as f:
        json.dump(build(), f, indent=1, ensure_ascii=True)
        f.write("\n")
    print(f"wrote {OUT}")
