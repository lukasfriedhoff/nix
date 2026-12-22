---
name: glkvm-remote-ops
description: Watch and operate a remote console through a GL.iNet Comet (GLKVM, PiKVM-derived) IP-KVM — headless screenshots, a settle/checkpoint watch loop, and HID keyboard/mouse injection with probe-first focus verification. Use whenever the user asks to watch, read, or type into a console behind their KVM, or to advise alongside an agent running on that screen.
---

# GLKVM remote ops (GL.iNet Comet)

Operate a console attached to a **GL.iNet Comet** IP-KVM — a PiKVM-derived
Buildroot/aarch64 box running `kvmd`. The concrete SSH target (`root@<kvm-ip>`)
is private: take it from agent memory or ask the user, export it as
`KVM_HOST`, and never commit it anywhere.

Default posture is **advice-only**: watch and report. Inject keystrokes or
clicks only when the user asks for it in that session.

## Screenshots (headless, no GUI)

```bash
ssh "$KVM_HOST" \
  "curl -s --unix-socket /run/kvmd/ustreamer.sock http://localhost/snapshot" > frame.jpg
```

`http://localhost/state` on the same socket reports signal/resolution.

ustreamer is **on-demand**: after idle/reboot the socket is gone (curl exit 7).
Start it manually:

```bash
ssh "$KVM_HOST" "nohup /usr/bin/ustreamer --device=/dev/video0 \
  -r 3840x2160 --tcp-nodelay --vi-buffer-num=4 --vi-format=4 \
  --unix=/run/kvmd/ustreamer.sock --unix-rm --unix-mode=0666 \
  --jpeg-sink=kvmd::ustreamer::jpeg >/tmp/ustreamer.log 2>&1 & sleep 7; \
  curl -s --unix-socket /run/kvmd/ustreamer.sock http://localhost/state; true"
```

Traps: do **not** pass `--venc-format=h264` (expects a number; just omit it).
Never `pkill -f` a pattern that appears in your own ssh command line (the
remote shell matches itself and dies) — use `pkill -x` or a split pattern.

## Hardware limits / EDID (the 4K story)

- The Comet's lt86102SXE HDMI bridge captures at most **4K@30**. A 4K@60
  source wedges the Rockchip video pipeline: D-state kernel threads, idle
  load ~10, `MIPI_CSI2 ERR` storm, kvmd dead. Only `reboot` recovers (~60 s).
- Fix is source-side: the EDID (kvmd web UI → EDID → Customize) must offer
  4K@30; the source then negotiates 3840x2160@30. `/etc/kvmd/main.yaml`
  streamer cmd carries `-r 3840x2160`.
- Load ~8.5 while actively encoding 4K30 is **normal**, not the wedge.

## Watch loop

`scripts/watch.sh` captures every `KVM_INTERVAL` (2 s), archives distinct
frames, and exits on SETTLE (screen quiet on an unreported state) or
CHECKPOINT (`KVM_CHECKPOINT`, 60 s) so the agent is re-invoked to review.

```bash
export KVM_HOST=root@<kvm-ip>
export KVM_WATCH_DIR=$SCRATCHPAD/comet          # state + archive
date -d '+12 hours' +%s > $KVM_WATCH_DIR/watch_until.epoch
# launch via run_in_background (NEVER `& disown` — breaks notifications)
bash scripts/watch.sh
```

On each wake: `tail` the task output for the exit reason, Read the newest
archived frame, report deltas, re-arm. Kill a stray instance by PID with a
self-safe pattern: `Pn='watch''.sh'; pgrep -f "$Pn" | grep -v $$`.

## HID keyboard injection

Deploy `scripts/hidtype.py` to the KVM (`scp … $KVM_HOST:/tmp/`). It writes
8-byte boot-keyboard reports to `/dev/hidg0` using **US** scancodes.

```bash
printf 'text' | ssh "$KVM_HOST" "python3 /tmp/hidtype.py --stdin"   # type
ssh "$KVM_HOST" "python3 /tmp/hidtype.py --bs 5"                    # backspaces
ssh "$KVM_HOST" "python3 /tmp/hidtype.py --enter"                   # submit
```

**Protocol — non-negotiable:**
1. **Probe first**: type one harmless char (`x`), snapshot, verify where it
   landed *and* how it rendered. Focus moves while you type (users click,
   popups spawn) — never assume.
2. **Never send Enter until the full text is verified on screen.** Typed text
   without Enter is inert everywhere, including shells.
3. Wrong window? The text is harmless; tell the user to `Ctrl+C` (shell) or
   `Ctrl+U` (TUI input) — or backspace it out yourself if focus is certain.
4. Focus thieves: gpg pinentry / keyring unlock dialogs grab all keystrokes
   and respawn on retry; meeting reminders and IM windows too. If typed text
   vanished, suspect a popup, snapshot, stop.
5. Keyboard layout: scancodes are layout-dependent. If the probe renders
   wrong (e.g. `y`→`z`), the target is on QWERTZ — transcode before sending:
   `sed -e 'y/yzYZ/zyZY/' -e 's/-/\//g'` covers letters and hyphens; avoid
   other symbols or extend the map.
6. Long messages: type, snapshot, verify verbatim, then `--enter`.

## HID mouse injection

`scripts/hidmouse.py` on the KVM writes 7-byte absolute reports to
`/dev/hidg1` (0–32767 range mapped to 3840x2160 pixels):

```bash
ssh "$KVM_HOST" "python3 /tmp/hidmouse.py 954 1965 click"  # left-click px
ssh "$KVM_HOST" "python3 /tmp/hidmouse.py 1920 1080"       # move only
```

- **Multi-monitor caveat**: absolute coords span the *entire* virtual
  desktop of the attached machine. If clicks land nowhere visible, a second
  monitor exists — a center-move test shows whether the cursor appears at
  the captured screen's center; otherwise ask the user.
- To focus a window: click into its input area, then run the keyboard probe.

## Privacy rules (hard)

- Never transcribe credentials, tokens, private key material, password
  dialogs, e-mail, chat, calendar, or contact lists seen in frames.
- Pause captures during password entry; **scrub** (delete) archived frames
  containing such content at every wake while it is on screen.
- Anything from the watched environment stays out of external services.

## Typical session shape

1. Snapshot → orient (ask the user to name the window layout).
2. Watch loop armed with a deadline; advise on SETTLE/CHECKPOINT wakes.
3. When asked, type questions/directives into the on-screen agent
   (focus-click → probe → type → verify → Enter) or run read-only
   diagnostics in a shell the user designates, one command per round-trip,
   reading results from frames.
