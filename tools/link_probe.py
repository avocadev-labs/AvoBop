#!/usr/bin/env python3
"""link_probe.py — talks to a running AVO BOP Link like the device does (docs/LINK.md). Prints the /status reply;
with --read it also asks the BopPad for its presets and prints every SysEx reply's length and first bytes.
Usage: python3 tools/link_probe.py [--read]"""
import socket
import struct
import sys
import time

LINK_PORT, REPLY_PORT = 47480, 47481
READ_PRESETS = [0xF0, 0x00, 0x01, 0x5F, 0x7A, 0x75, 0x00, 0x01, 0x33, 0x05, 0xF7]


def pad(b):
    return b + b"\0" * (4 - len(b) % 4)


def osc(address, ints):
    return pad(address.encode()) + pad(("," + "i" * len(ints)).encode()) + b"".join(struct.pack(">i", i) for i in ints)


def main():
    rx = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    rx.bind(("127.0.0.1", REPLY_PORT))
    rx.settimeout(3)
    tx = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    tx.sendto(osc("/hello", []), ("127.0.0.1", LINK_PORT))
    print(rx.recv(1024), flush=True)
    if "--read" not in sys.argv:
        return
    tx.sendto(osc("/sysex", READ_PRESETS), ("127.0.0.1", LINK_PORT))
    end = time.time() + 4      # the link's /status heartbeat keeps arriving: stop after a fixed time
    while time.time() < end:
        try:
            d = rx.recv(65536)
        except socket.timeout:
            break
        if d.startswith(b"/sysex"):
            print(len(d), d[:48], flush=True)


if __name__ == "__main__":
    main()
