#!/usr/bin/env python3
"""Type text via the OTG keyboard gadget /dev/hidg0 (US layout scancodes)."""
import sys, time, argparse

K = {}  # char -> (modifier, keycode)
for i, c in enumerate("abcdefghijklmnopqrstuvwxyz"):
    K[c] = (0, 4 + i)
    K[c.upper()] = (2, 4 + i)
for i, c in enumerate("1234567890"):
    K[c] = (0, 30 + i)
SH = {"!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6",
      "&": "7", "*": "8", "(": "9", ")": "0"}
for s, b in SH.items():
    K[s] = (2, K[b][1])
K.update({
    " ": (0, 44), "-": (0, 45), "_": (2, 45), "=": (0, 46), "+": (2, 46),
    "[": (0, 47), "{": (2, 47), "]": (0, 48), "}": (2, 48),
    "\\": (0, 49), "|": (2, 49), ";": (0, 51), ":": (2, 51),
    "'": (0, 52), '"': (2, 52), "`": (0, 53), "~": (2, 53),
    ",": (0, 54), "<": (2, 54), ".": (0, 55), ">": (2, 55),
    "/": (0, 56), "?": (2, 56), "\n": (0, 40), "\t": (0, 43),
})
BS = (0, 42)

def put(f, mod, key, dt):
    f.write(bytes([mod, 0, key, 0, 0, 0, 0, 0])); f.flush()
    time.sleep(dt)
    f.write(bytes([0] * 8)); f.flush()
    time.sleep(dt)

def main():
    p = argparse.ArgumentParser()
    p.add_argument("--text", default="")
    p.add_argument("--stdin", action="store_true")
    p.add_argument("--bs", type=int, default=0, help="send N backspaces")
    p.add_argument("--enter", action="store_true")
    p.add_argument("--delay", type=float, default=0.012)
    a = p.parse_args()
    text = sys.stdin.read() if a.stdin else a.text
    with open("/dev/hidg0", "wb") as f:
        for _ in range(a.bs):
            put(f, *BS, a.delay)
        for ch in text:
            if ch not in K:
                continue
            put(f, *K[ch], a.delay)
        if a.enter:
            put(f, 0, 40, a.delay)

if __name__ == "__main__":
    main()
