#!/usr/bin/env bash
# No libvirt calls. An exported shell function takes precedence over virsh.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"
virsh() {
  shift 2 # --connect URI
  case "$1" in
    dominfo) [[ "$2" == srv1 ]] ;;
    domstate) echo "shut off" ;;
    list) printf 'srv1\nsrv10\n' ;;
    domblklist)
      printf 'Type   Device Target Source\n--------------------------------------\n'
      printf 'file   disk   vda    /pool/%s.qcow2\n' "$2"
      printf 'file   disk   vdb    /pool/shared.qcow2\n'
      printf 'file   cdrom  sda    /pool/install.iso\n'
      ;;
    vol-list)
      printf 'Name Path\n-------------------------\n'
      for vol in srv1.qcow2 srv10.qcow2 shared.qcow2 install.iso; do
        printf '%s /pool/%s\n' "$vol" "$vol"
      done
      ;;
    vol-path) echo "/pool/$2" ;;
    vol-info) echo 'Type: file' ;;
    *) echo "unexpected virsh $*" >&2; return 1 ;;
  esac
}
export -f virsh
preview() { bash ./remove-qemu-vm.sh --dry-run --pool default "$@" 2>&1; }

result=$(preview --name srv1)
[[ "$result" == *"vol-delete srv1.qcow2 default"* ]]
[[ "$result" != *"vol-delete srv10"* && "$result" != *"vol-delete shared"* && "$result" != *"vol-delete install"* ]]
result=$(preview --name srv)
[[ "$result" != *"vol-delete"* ]]
result=$(preview --name srv1 --volume explicit.qcow2)
[[ "$result" == *"vol-delete explicit.qcow2"* && "$result" != *"vol-delete srv"* ]]
result=$(preview --name absent --prefix srv10)
[[ "$result" == *"vol-delete srv10.qcow2"* ]]
if preview --name srv --prefix "" >/dev/null; then exit 1; fi
echo "VM cleanup selection tests passed"
