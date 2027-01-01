#!/usr/bin/env bash
# Remote half of unlock.sh, separate so the initrd-ssh-unlock VM test runs the
# same code. Prints the shell script the initrd runs; the passphrase arrives
# on its stdin without a trailing newline.
unlock_remote_script() {
  local remote_path="${1:-/crypt-ramfs/passphrase}"
  cat <<EOF
if [ -d /run/systemd/system ]; then
  # systemd stage 1 (NixOS 26.11+). sshd can be up before the disk prompt is,
  # and the agent exits at once when nobody is asking.
  i=0
  until ls /run/systemd/ask-password/ask.* >/dev/null 2>&1; do
    i=\$((i + 1))
    if [ "\$i" -gt 60 ]; then echo "no passphrase prompt is waiting" >&2; exit 1; fi
    sleep 1
  done
  { cat; echo; } | systemd-tty-ask-password-agent --query
else
  # Scripted stage 1 (NixOS 26.05 and older).
  umask 077; install -m 600 /dev/stdin '${remote_path}'
fi
EOF
}
