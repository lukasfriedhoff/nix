#!/usr/bin/env python3
"""Absolute mouse via /dev/hidg1: move to pixel (x,y) on 3840x2160 and optionally left-click."""
import sys, time
x, y = int(sys.argv[1]), int(sys.argv[2])
click = len(sys.argv) > 3 and sys.argv[3] == "click"
hx = max(0, min(32767, round(x / 3839 * 32767)))
hy = max(0, min(32767, round(y / 2159 * 32767)))
def rep(b):
    return bytes([b, hx & 0xFF, hx >> 8, hy & 0xFF, hy >> 8, 0, 0])
with open("/dev/hidg1", "wb") as f:
    f.write(rep(0)); f.flush(); time.sleep(0.05)
    if click:
        f.write(rep(1)); f.flush(); time.sleep(0.08)
        f.write(rep(0)); f.flush()
