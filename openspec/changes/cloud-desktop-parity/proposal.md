# Cloud Desktop: parity with the Sway workstations

## Problem Statement

The streamed desktop (`cloud-desktop`, Selkies + Sunshine/Moonlight) carries the "tux" Home
Manager profile but is built on the stable release set, without a desktop-environment layer.
In practice it does not look or behave like the workstations it is meant to stand in for:

- Stable Home Manager has no `programs.noctalia`, so the session falls back to Waybar while
  tux and lenovo run the Noctalia shell.
- Fonts reach the workstations partly through GNOME and partly through the user profile; the
  image has neither path, and its font list grew one host-local entry at a time.
- Applications that the workstations get from the GNOME layer (Firefox, the file manager, the
  keyring) or from per-host blocks duplicated in tux and lenovo (herdr, the Nextcloud client)
  are missing.
- Session fixes lived as drop-ins on the home volume; the Moonlight server name is the pod
  name and changes with every rollout; a dead compositor leaves both streamers attached to
  nothing.
- The account in the pod has no password, and no age key reaches the cluster to deliver one.

## Goals

- The streamed session is the tux/lenovo Sway session: Noctalia, the same bindings, theme and
  cursor.
- Every font family the workstation session resolves is provided by one shared module that the
  workstations and the image all enable.
- The application set is the union of tux and lenovo (plus what only tab has), minus what a
  headless privileged pod cannot or must not run. Duplicated host blocks become one module.
- No home-volume workaround is needed for a correct session; Sunshine keeps its name and its
  pairings across rollouts and comes back after the compositor or the portal restarts.
- The pod can take the login password from a hash file mounted at runtime. No secret material
  enters this repository.

## Approach

1. **Release set** — `cloud-desktop` moves to the unstable host builder that tux and lenovo
   use, without the GNOME/GDM/laptop default layer (`mkUnstableHostWith baseDesktopDefaults`).
   The docker-image profile is imported through `modulesPath`, so it follows the host's
   nixpkgs.
2. **Fonts** — `desktop.fonts`: the stylix families, the icon and emoji fonts the bars use,
   and the GNOME/X11 families applications fall back to, as system `fonts.packages`.
3. **Applications** — `desktop.personalWorkstation.session` holds what tux and lenovo
   duplicated (Nextcloud client unit, herdr, uinput access). The host adds the GNOME-layer
   applications it lacks without enabling the GNOME session itself.
4. **Session lifecycle** — `sway-session.target` is stopped whenever the compositor unit goes
   down, so both streamers, the portals and the shell restart against the new compositor.
   Sunshine is ordered after and `PartOf` the portals, PipeWire and pipewire-pulse, restarts
   always, and pipewire-pulse is pulled back in by every PipeWire start. Its name is pinned
   (`lukasf.sunshine.serverName`); pairing state already lives in `~/.config/sunshine` on the
   home volume and is left where it is.
5. **Findings from the live pod (2026-12-28)** — PipeWire's X11 bell module is switched off
   (it segfaulted the daemon when Xwayland idled out); the encoder is named (`vulkan`) so the
   nvenc probe no longer kills xdg-desktop-portal-wlr; gammastep is really off
   (`desktop.sway.nightLight`); the output follows the Moonlight client's mode
   (`lukasf.sunshine.swayOutputMode`).
6. **Password** — `users.users.<user>.hashedPasswordFile = /var/lib/login-password/hash`, a
   mounted Kubernetes Secret (key `hash`, one crypt(3) line). `/etc/shadow` is on the
   container's ephemeral layer, so activation creates the account at every pod start and reads
   the file then; a missing file only warns. No oneshot is needed.
7. **Image pipeline** — the push step writes the archive to a file after a free-space check
   instead of piping it into skopeo, and pushes that cannot affect the image skip the job.

## Files Affected

- `flake.nix` - `mkUnstableHostWith`, `cloud-desktop` on the unstable set
- `hosts/personal/cloud-desktop/{configuration,container}.nix` - shell, applications,
  lifecycle, password file, sleep targets masked, PipeWire and encoder fixes
- `hosts/personal/{tux-h4xx-01,lenovo-h4xx-03}/configuration.nix` - use the shared modules
- `modules/features/desktop/fonts/nixos.nix` - new
- `modules/features/desktop/personal-workstation/{nixos,home}.nix` - `session` option
- `modules/features/desktop/sway/{nixos,home}.nix` - `nightLight` option
- `modules/features/sunshine/nixos.nix` - `serverName`, `swayOutputMode`, restart propagation
- `nix/tests.nix` - `desktop-fonts`
- `.forgejo/workflows/cloud-desktop-image.yml` - archive to a file, space check, paths-ignore

## Risks & Considerations

- A `develop` push rebuilds the image and restarts the live session. The unstable closure is
  a different one; the first build after the merge is a full image build and push.
- Noctalia has not run on a headless wlroots output before. Its session menu can ask logind to
  suspend, which in a privileged pod would reach the node; the sleep targets are masked.
- With a password the account can use `sudo` inside a privileged pod. That is the purpose of
  setting one, and it makes the Selkies and Moonlight logins the boundary for node access.
- tux and lenovo gain system-level font packages and move three duplicated blocks into a
  module. They are rebuilt by hand; nothing changes until then.
- The Vulkan encoder is right for srv4's GPU. On a node without a render node Sunshine drops
  it after a failed validation and walks the remaining encoders (nvenc probe included) down
  to libx264, i.e. the pre-change behaviour.
- The image push needs about 45 GB on the runner's dind volume at its peak (closure plus
  archive). The 60 Gi volume does not reliably have that; the job now says so instead of
  hanging.
