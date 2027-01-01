#!/usr/bin/env bash
# Set the login password of one host: hash it, encrypt it, commit it.
set -euo pipefail

# shellcheck source=../lib/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

usage() {
  cat <<'EOF'
Usage: set-login-password.sh [--no-commit] <host>

Asks for a new login password, hashes it with yescrypt and writes it encrypted to
  <nix-secrets>/secrets/profiles/personal/{servers,desktops}/<host>/login-password-hash.txt

<host> "cloud-desktop" writes the Kubernetes secret in flux-cluster instead
(default: ../flux-cluster, override with FLUX_CLUSTER_DIR).

The password is never shown, stored or passed as an argument. It is refused
when another login password hash in nix-secrets already uses it. The script
commits locally and does not push.
EOF
}

commit=true
host=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-commit) commit=false; shift;;
    -h|--help) usage; exit 0;;
    -*) die "unknown argument: $1";;
    *) [[ -z "$host" ]] || die "only one host at a time"; host="$1"; shift;;
  esac
done
[[ -n "$host" ]] || { usage >&2; exit 1; }
[[ "$host" =~ ^[a-z0-9-]+$ ]] || die "invalid host name: ${host}"

for cmd in git sops mkpasswd perl; do need_cmd "$cmd"; done

secrets_dir="$(secrets_root)"
personal="secrets/profiles/personal"

if [[ "$host" == cloud-desktop ]]; then
  repo="$(cd "${FLUX_CLUSTER_DIR:-${secrets_dir}/../flux-cluster}" && pwd)"
  file="overlays/homelab/secrets/cloud-desktop-login-password.yaml"
  [[ -f "${repo}/${file}" ]] || die "missing ${repo}/${file}"
else
  repo="$secrets_dir"
  if [[ -d "${repo}/${personal}/servers/${host}" ]]; then
    file="${personal}/servers/${host}/login-password-hash.txt"
  elif [[ -d "${repo}/${personal}/desktops/${host}" ]]; then
    file="${personal}/desktops/${host}/login-password-hash.txt"
  else
    die "no secrets directory for ${host} below ${repo}/${personal}"
  fi
  # Without its own rule the file would fall through to the one that lets
  # every server decrypt it.
  grep -qF "/${host}/login-password-hash" "${repo}/.sops.yaml" \
    || die "${repo}/.sops.yaml has no rule for ${host}/login-password-hash.txt"
fi
git -C "$repo" diff --quiet HEAD -- "$file" || die "${repo}/${file} has uncommitted changes"

if [[ -t 0 ]]; then
  read -rsp "New password for ${host}: " password; echo >&2
  read -rsp "Repeat: " repeated; echo >&2
  [[ "$password" == "$repeated" ]] || die "the passwords differ"
  unset repeated
else
  IFS= read -r password
fi
[[ ${#password} -ge 12 ]] || die "use at least 12 characters"

# crypt(3) of the password with an existing hash as the salt gives that hash
# back when the password is the same. Both go through stdin.
while IFS= read -r other; do
  [[ "${repo}/${file}" == "$other" ]] && own=" (its current password)" || own=""
  hash="$(sops decrypt --input-type json --output-type binary "$other" 2>/dev/null)" || {
    log "cannot decrypt ${other#"${secrets_dir}/"}, not checked for reuse"
    continue
  }
  if printf '%s\n%s\n' "$password" "$hash" | perl -e '
      chomp(my $p = <STDIN>); chomp(my $h = <STDIN>);
      my $c = crypt($p, $h); exit(defined $c && $c eq $h ? 0 : 1)'; then
    die "already used in ${other#"${secrets_dir}/"}${own}; choose another one"
  fi
done < <(find "${secrets_dir}/${personal}" -name 'login-password-hash.txt' | sort)

hash="$(printf '%s' "$password" | mkpasswd -m yescrypt -s)"
unset password
[[ "$hash" == '$y$'* ]] || die "mkpasswd did not return a yescrypt hash"

cd "$repo"
if [[ "$host" == cloud-desktop ]]; then
  printf '"%s"' "$(printf '%s' "$hash" | base64 -w0)" \
    | sops set --value-stdin "$file" '["data"]["hash"]'
else
  tmp="$(mktemp "${file}.XXXXXX")"
  trap 'rm -f "$tmp"' EXIT
  printf '%s\n' "$hash" | sops encrypt --input-type binary --output-type binary \
    --filename-override "$file" > "$tmp"
  [[ "$(sops decrypt --input-type json --output-type binary "$tmp")" == "$hash" ]] \
    || die "the encrypted file does not decrypt to the new hash"
  chmod 644 "$tmp"
  mv "$tmp" "$file"
fi
log "wrote ${repo}/${file}"

if [[ "$commit" == true ]]; then
  git add -- "$file"
  git commit -q -m "feat(${host}): set the login password" -- "$file"
  log "committed, not pushed"
fi
if [[ "$host" == cloud-desktop ]]; then
  log "next: push flux-cluster, then restart the cloud desktop"
else
  log "next: push nix-secrets, then run 'nix flake update nix-secrets' in nix and push that"
fi
