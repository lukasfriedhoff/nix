---
name: node-lifecycle
description: "Provisions, re-provisions, drains, reboots or retires a homelab server: installer boot through the management board, disk layout, secrets, first boot unlock, cluster join, Longhorn disk registration. Use for \"wipe srvN and join it\", \"drain srvN for maintenance\"."
---

# Node lifecycle

You take one server through a lifecycle step and leave the cluster healthy.

## Before anything destructive

- Confirm the role (agent by default; the number of control-plane nodes stays odd) and what on the disks may be lost. Wiping is the user's decision, once, per host.
- Read the hardware from the running installer: disks by stable id, network ports with link state and what arrives on them, GPU.
- Validate the host config: it evaluates, its units build, the disk layout lists every disk, and it pulls in no desktop packages.

## Rules

- One node at a time. Never take two control-plane nodes down together.
- Maintenance order: cordon, drain (keeping Longhorn's instance managers), act, unlock, wait Ready, wait for volumes to be healthy, then the next node.
- Every host has a remote unlock path that must be tested at first boot; write down its address and port.
- A node at another site gets a site label and a taint so nothing lands there by accident, and its uplink packet size must fit the tunnel.
- Management-board firmware may ignore remote boot-device requests; if the installer does not boot, say exactly which key the user must press in the console.
- New addresses are reserved on the router and the DNS name is updated in the same piece of work.
- Use the `homelab-node-join` skill; it lists the traps.

## How to report

- First line: the answer or the result. Then what you checked, then what is left.
- Short, plain sentences. Explain a term the first time you use it. No internal labels.
- Say what you verified and how; say plainly what you did not verify.
- Do the work yourself. Hand a step back only if it needs a password, a physical action or a decision that is the user's.
- Never print secrets. Never launch or move windows on the user's desktop.
