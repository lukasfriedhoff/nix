# xdg-desktop-portal-wlr 0.9.0 crashes when a screencast session is closed
# while its buffer-dequeue retry timer is armed: the instance teardown frees
# the timer and the PipeWire state-change handler then frees it again
# through a stale pointer (see the patch header). Sunshine closes such a
# session on every encoder probe and client disconnect.
#
# Not part of linuxOverlays: only hosts that capture through the portal take
# it (lukasf.sunshine.portal), so the others keep the cached package. Drop
# overlay and patch once upstream has the fix.
_final: prev: {
  xdg-desktop-portal-wlr = prev.xdg-desktop-portal-wlr.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [
      ./patches/xdg-desktop-portal-wlr-process-retry-uaf.patch
    ];
  });
}
