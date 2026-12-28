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
4. **Session lifecycle** — the session target follows the compositor unit, Sunshine follows
   the portal and PipeWire, and its name and state directory are pinned.
5. **Password** — `lukasf.loginPasswordFile`: a oneshot applies a crypt(3) hash from a mounted
   file with `chpasswd -e`; absent file, no change.

## Files Affected

- `flake.nix` - `mkUnstableHostWith`, `cloud-desktop` on the unstable set
- `hosts/personal/cloud-desktop/{configuration,container}.nix` - shell, applications,
  lifecycle, password file, sleep targets masked
- `hosts/personal/{tux-h4xx-01,lenovo-h4xx-03}/configuration.nix` - use the shared modules
- `modules/features/desktop/fonts/nixos.nix` - new
- `modules/features/desktop/personal-workstation/{nixos,home}.nix` - `session` option
- `modules/features/login-password-file/nixos.nix` - new
- `modules/features/sunshine/nixos.nix` - `serverName`, `stateDir`, restart propagation
- `nix/tests.nix` - `desktop-fonts`, `login-password-file`

## Risks & Considerations

- A `develop` push rebuilds the image and restarts the live session. The unstable closure is
  a different one; the first build after the merge is a full image build and push.
- Noctalia has not run on a headless wlroots output before. Its session menu can ask logind to
  suspend, which in a privileged pod would reach the node; the sleep targets are masked.
- With a password the account can use `sudo` inside a privileged pod. That is the purpose of
  setting one, and it makes the Selkies and Moonlight logins the boundary for node access.
- tux and lenovo gain system-level font packages and move three duplicated blocks into a
  module. They are rebuilt by hand; nothing changes until then.
