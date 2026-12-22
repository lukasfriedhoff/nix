#!/usr/bin/env bash
# Screen-watch loop for a GLKVM (PiKVM-derived) IP-KVM.
# Captures JPEG frames over SSH from the KVM's ustreamer unix socket,
# archives every *distinct* frame, and exits so the calling agent gets
# re-invoked (via its background-task notification) to review:
#   exit 0  SETTLE      screen quiet on a state not yet reported
#   exit 0  CHECKPOINT  forced review while output keeps streaming
#   exit 3  DEADLINE    watch_until.epoch passed
#
# Config via environment:
#   KVM_HOST       ssh target, e.g. root@<kvm-ip>  (required)
#   KVM_WATCH_DIR  state/archive dir     (required; e.g. $SCRATCHPAD/comet)
#   KVM_INTERVAL   capture interval sec  (default 2)
#   KVM_CHECKPOINT max sec between reviews (default 60)
#
# IMPORTANT: launch via the agent harness' run_in_background — never with
# `& disown` inside a foreground call (kills completion notifications).
set -u
C=${KVM_HOST:?set KVM_HOST}
D=${KVM_WATCH_DIR:?set KVM_WATCH_DIR}
A=$D/archive; LOG=$D/watch.log; Q=$D/review_queue.txt; mkdir -p "$A"
INT=${KVM_INTERVAL:-2}
CHECK=${KVM_CHECKPOINT:-60}
LR=$( [ -f "$D/last_reported.md5" ] && cat "$D/last_reported.md5" || echo "" )
last=""; static=0; lastreview=$(date +%s)
cap(){ ssh -o BatchMode=yes -o ConnectTimeout=6 "$C" "curl -s -m 5 --unix-socket /run/kvmd/ustreamer.sock http://localhost/snapshot" > "$1" 2>/dev/null; }
echo "$(date +%T) start int=${INT}s check=${CHECK}s LR=${LR:0:8}" >> "$LOG"
while :; do
  U=$( [ -f "$D/watch_until.epoch" ] && cat "$D/watch_until.epoch" || echo 0 )
  [ "$(date +%s)" -ge "$U" ] && { echo "$(date +%T) deadline" >> "$LOG"; echo "WATCH_DEADLINE latest=$(ls -1t $A/*.jpg 2>/dev/null|head -1)"; exit 3; }
  tmp="$D/_t.jpg"; cap "$tmp"
  if [ ! -s "$tmp" ]; then echo "$(date +%T) empty" >> "$LOG"; sleep "$INT"; continue; fi
  m=$(md5sum "$tmp" | cut -d' ' -f1)
  if [ "$m" != "$last" ]; then
     g="$A/a_$(date +%H%M%S)_${m:0:6}.jpg"; mv "$tmp" "$g"; echo "$g" >> "$Q"
     last="$m"; static=0; echo "$(date +%T) new ${m:0:8} -> $(basename $g)" >> "$LOG"
     ls -1t "$A"/*.jpg 2>/dev/null | tail -n +400 | xargs -r rm -f
  else
     rm -f "$tmp"; static=$((static+1))
  fi
  now=$(date +%s)
  if [ "$static" -ge 2 ] && [ "$m" != "$LR" ]; then
     echo "$m" > "$D/last_reported.md5"; LR="$m"; lastreview=$now
     echo "$(date +%T) SETTLE" >> "$LOG"; echo "SETTLE latest=$(ls -1t $A/*.jpg|head -1)"; exit 0
  fi
  if [ $((now - lastreview)) -ge "$CHECK" ]; then
     echo "$(date +%T) CHECKPOINT" >> "$LOG"; echo "CHECKPOINT latest=$(ls -1t $A/*.jpg|head -1)"; exit 0
  fi
  sleep "$INT"
done
