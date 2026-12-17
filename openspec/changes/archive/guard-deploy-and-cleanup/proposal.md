# Guard deployment and cleanup

## Problem and goals
The review found that CI can skip evaluations or advance deploy to an unchecked revision. Standalone Home Manager outputs fail to evaluate. VM removal can match unrelated disks, and login cleanup can interrupt active GPG sessions.

## Approach
Check all three output families in both CI workflows and promote only the tested revision. Use the existing base home module in flake.nix. Limit sops-age cleanup to new fallback sockets on Linux. Use explicit selectors or attached disk paths in remove-qemu-vm.sh.

## Risks
A stale mirror will block promotion. Ambiguous or orphaned disks may need explicit cleanup. Test with disposable fixtures and offline evaluation without deployment.

## Completion
Verified locally on 2026-12-17. Both standalone homes, the Darwin system and the NixOS flake evaluate. The formatter passed on changed files. Mocked CI, GPG and libvirt tests covered discovery and cleanup failures.
