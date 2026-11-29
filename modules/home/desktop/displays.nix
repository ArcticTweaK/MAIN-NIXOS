{ config, lib, pkgs, osConfig ? null, ... }:

# ─────────────────────────────────────────────────────────────────────────────
#  The safety net half of the display-race fix. The root-cause half — telling
#  the SDDM greeter the rotation so nothing rotates mid-startup — lives in
#  modules/nixos/desktop/displays.nix, and that module's header carries the
#  full diagnosis. Read it first.
#
#  Why a repair loop exists in a config that otherwise refuses them: the thing
#  being defended against is a RACE, and the greeter fix narrows the window
#  rather than proving it shut. A race that is merely unlikely still bites on
#  the morning you have something to do. This makes the OUTCOME deterministic
#  even when the race is lost, which is the property that was missing.
#
#  It is written to be inert on a good boot: it compares live geometry against
#  the declared layout and exits without touching anything if they agree.
# ─────────────────────────────────────────────────────────────────────────────

let
  # Everything comes from the SYSTEM options. This module declares none of its
  # own: the monitor facts and the decision to reconcile are one set of facts
  # about one machine, declared once in the manifest, and a second copy in the
  # home namespace could only ever drift from it.
  sys =
    if osConfig != null then osConfig.arctic.desktop.displays else null;

  sysDisplays = if sys != null && sys.enable then sys.outputs else [ ];

  settleSeconds = if sys != null then sys.settleSeconds else 8;

  # kscreen-doctor speaks a THIRD rotation vocabulary, different from both
  # KWin's config file and KWin's numeric enum. Mapped once, here.
  rotationArg = {
    Normal = "none";
    Rotated90 = "left";
    Rotated180 = "inverted";
    Rotated270 = "right";
    Flipped = "flipped";
    Flipped90 = "flipped90";
    Flipped180 = "flipped180";
    Flipped270 = "flipped270";
  };

  swapsAxes = t: lib.elem t [ "Rotated90" "Rotated270" "Flipped90" "Flipped270" ];

  # What kscreen-doctor should report once the layout is right. A rotated panel
  # reports swapped dimensions, so comparing this (rather than just position)
  # is what detects a LOST ROTATION — the actual failure mode.
  expectedFor = o:
    let
      w = if swapsAxes o.transform then o.height else o.width;
      h = if swapsAxes o.transform then o.width else o.height;
    in
    "${o.connectorName} ${toString o.x},${toString o.y} ${toString w}x${toString h}";

  expectedLines = lib.concatStringsSep "\n" (map expectedFor sysDisplays);

  # One atomic apply of the whole layout. Setting properties in separate calls
  # is what leaves KWin half-configured.
  layoutArgs = lib.concatStringsSep " " (
    map (o:
      "output.${o.connectorName}.rotation.${rotationArg.${o.transform}} "
      + "output.${o.connectorName}.position.${toString o.x},${toString o.y}"
    ) sysDisplays
  );

  reconcile = pkgs.writeShellApplication {
    name = "arctic-display-reconcile";
    runtimeInputs = [
      pkgs.kdePackages.libkscreen # kscreen-doctor
      pkgs.coreutils
      pkgs.gnused
      pkgs.gawk
      pkgs.systemd
    ];
    text = ''
      # Let KWin and plasmashell finish fighting over the outputs. Polls for a
      # responsive kscreen first, so this does not itself race the race.
      deadline=$(( SECONDS + 30 ))
      while [ "$SECONDS" -lt "$deadline" ]; do
        kscreen-doctor -o >/dev/null 2>&1 && break
        sleep 1
      done
      sleep ${toString settleSeconds}

      live_geometry() {
        # "Output: 1 DP-4 <uuid>" opens a stanza; "Geometry: 0,0 1440x2560"
        # inside it is the one line we want. Colour codes stripped first.
        kscreen-doctor -o 2>/dev/null \
          | sed 's/\x1b\[[0-9;]*m//g' \
          | awk -v want="$1" '
              $1 == "Output:" { inblk = ($3 == want) }
              inblk && $1 == "Geometry:" { print $2 " " $3; exit }
            '
      }

      mismatch=0
      while read -r conn pos dims; do
        [ -n "$conn" ] || continue
        live=$(live_geometry "$conn")
        if [ -z "$live" ]; then
          echo "reconcile: $conn not present, skipping"
        elif [ "$live" != "$pos $dims" ]; then
          echo "reconcile: $conn is '$live', want '$pos $dims' -> repair needed"
          mismatch=1
        else
          echo "reconcile: $conn ok ($live)"
        fi
      done <<EOF
      ${expectedLines}
      EOF

      if [ "$mismatch" -eq 0 ]; then
        echo "reconcile: layout already correct, doing nothing"
        exit 0
      fi

      echo "reconcile: applying layout"
      kscreen-doctor ${layoutArgs} || echo "reconcile: kscreen-doctor exited $?"
      sleep 2

      # plasmashell sizes its desktop views from the geometry it saw at startup
      # and does not reliably resize when the output changes under it. A restart
      # is what actually fixed the "desktop drawn into a fraction of the panel"
      # symptom by hand on 2026-11-01. Applications are untouched; only the
      # panels and the desktop redraw.
      echo "reconcile: restarting plasmashell to resize desktop views"
      systemctl --user restart plasma-plasmashell.service || true
    '';
  };
in
{
  config = lib.mkIf (sys != null && sys.enable && sys.reconcile && sysDisplays != [ ]) {
    systemd.user.services.arctic-display-reconcile = {
      Unit = {
        Description = "Repair the display layout if the Plasma startup race was lost";
        # After, not Requires: with no plasmashell there is nothing to
        # reconcile, and this should stay quietly out of the way.
        After = [ "plasma-plasmashell.service" ];
        PartOf = [ "graphical-session.target" ];
      };
      Service = {
        Type = "oneshot";
        ExecStart = lib.getExe reconcile;
        RemainAfterExit = false;
      };
      Install.WantedBy = [ "plasma-workspace.target" ];
    };
  };
}
