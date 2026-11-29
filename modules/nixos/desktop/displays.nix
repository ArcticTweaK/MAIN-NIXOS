{ config, lib, pkgs, ... }:

# ─────────────────────────────────────────────────────────────────────────────
#  Display layout, declared once and handed to everything that needs it.
#
#  This module exists because of a race, not because Plasma needs help laying
#  out monitors. The SDDM greeter runs its OWN KWin as the `sddm` user, with its
#  own config under /var/lib/sddm — so it never sees the user's rotation and
#  always brings a rotated panel up in its native landscape mode. The user's
#  KWin then has to rotate it DURING session startup, at the same moment
#  plasmashell is sizing its desktop views and plasma-manager's XDG autostart
#  script is writing containment config. Three actors, no ordering between
#  them. When KWin wins, the desktop is correct; when it loses, the view keeps
#  the pre-rotation size and you get a desktop drawn into a fraction of the
#  panel with the rest black, plus a cursor that lands away from where it is
#  drawn.
#
#  Observed on arctic 2026-11-01 (broken) and 2026-11-02 (fine) with IDENTICAL
#  config and identical startup logs, which is what identifies it as a race
#  rather than a lost setting. Things verified NOT to be the cause: the
#  wallpaper, HDR/WCG (disabling both changed nothing), XWayland (no X11 clients
#  at all), stale or duplicate containments, and the greeter's
#  `drmModeListLessees ... EACCESS` log noise — which appears on GOOD boots too.
#
#  The fix here is to remove the nondeterminism, in two halves:
#    1. this module — tell the GREETER the rotation, so nothing has to rotate
#       mid-startup and the race window closes;
#    2. modules/home/desktop/displays.nix — a reconciliation unit ordered after
#       plasmashell, as a safety net for when it loses anyway.
#  Either alone is an improvement; both is what makes it boring.
# ─────────────────────────────────────────────────────────────────────────────

let
  cfg = config.arctic.desktop.displays;

  # KWin writes this file as a list of two sections: "outputs" carries
  # per-monitor properties keyed by EDID, "setups" carries the arrangement and
  # references outputs BY INDEX into the list above. The index coupling is why
  # both halves are generated from one list here rather than declared twice.
  outputsSection = {
    name = "outputs";
    data = map (o: {
      inherit (o) connectorName edidHash edidIdentifier transform scale vrrPolicy;
    }) cfg.outputs;
  };

  setupsSection = {
    name = "setups";
    data = [
      {
        lidClosed = false;
        outputs = lib.imap0 (i: o: {
          enabled = true;
          outputIndex = i;
          position = { inherit (o) x y; };
          inherit (o) priority;
          replicationSource = "";
        }) cfg.outputs;
      }
    ];
  };

  greeterConfig = (pkgs.formats.json { }).generate "kwinoutputconfig.json" [
    outputsSection
    setupsSection
  ];
in
{
  options.arctic.desktop.displays = {
    enable = lib.mkEnableOption ''
      declaring this host's monitor layout so the SDDM greeter can apply it.

      Off by default: the layout is made of EDID hashes and connector names,
      which are facts about one specific set of monitors and meaningless on any
      other host. A single-monitor machine, or any machine with no rotated
      panel, does not need this at all — the race it defuses only bites when
      something has to be rotated during session startup
    '';

    reconcile = lib.mkEnableOption ''
      a login-time check that repairs the layout if the startup race was lost.

      Declared here, next to the layout it defends, but IMPLEMENTED in
      modules/home/desktop/displays.nix as a systemd user unit — the compositor
      is per-session, so the repair has to run in the session. The home module
      reads this through osConfig, which keeps the monitor facts declared
      exactly once and stops the two halves drifting apart.

      Inert when the layout is already correct: it compares first and exits
      without touching anything, so a good boot costs a few log lines and no
      flicker. Retire it once the greeter half has proven sufficient for a few
      weeks, and keep the option so it can come back without being rewritten
    '';

    settleSeconds = lib.mkOption {
      type = lib.types.int;
      default = 8;
      description = ''
        How long the reconciliation unit waits after Plasma becomes responsive
        before judging the layout.

        Too short and it reads a mid-startup geometry and "repairs" something
        that was about to become correct on its own — i.e. it joins the race it
        exists to settle. Too long and a broken desktop stays broken longer
        than necessary. arctic reaches a steady state in roughly 5s, so 8
        leaves margin.
      '';
    };

    outputs = lib.mkOption {
      default = [ ];
      description = ''
        The monitors, in the order KWin should index them.

        ORDER IS LOAD-BEARING. KWin's "setups" section references outputs by
        index into its "outputs" list, so reordering this list silently
        reassigns positions to the wrong monitors. Append, do not insert.

        Every field here is copied from a WORKING
        ~/.config/kwinoutputconfig.json rather than invented — that file is the
        ground truth for what KWin accepts. Read the values back out of it with:

            python3 -c 'import json;d=json.load(open("$HOME/.config/kwinoutputconfig.json"));
            print(json.dumps([o for s in d if s["name"]=="outputs" for o in s["data"]], indent=1))'

        `edidHash` is what KWin matches on, so a monitor swapped for an
        identical model still needs its hash re-read.
      '';
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            connectorName = lib.mkOption {
              type = lib.types.str;
              example = "DP-4";
              description = "Connector, as `kscreen-doctor -o` names it.";
            };
            edidHash = lib.mkOption {
              type = lib.types.str;
              description = "KWin matches saved config on this, not on the connector.";
            };
            edidIdentifier = lib.mkOption {
              type = lib.types.str;
              example = "GBT 12806 16843009 34 2021 0";
              description = "Human-readable EDID string, for recognising the entry.";
            };
            transform = lib.mkOption {
              type = lib.types.enum [
                "Normal"
                "Rotated90"
                "Rotated180"
                "Rotated270"
                "Flipped"
                "Flipped90"
                "Flipped180"
                "Flipped270"
              ];
              default = "Normal";
              description = ''
                KWin's own name for the rotation. NOT kscreen-doctor's name for
                the same thing: `kscreen-doctor` says `rotation.right` and
                reports `Rotation: 8` for what this file calls `Rotated270`.
                Three vocabularies for one concept — take this value from
                kwinoutputconfig.json, never from the CLI.
              '';
            };
            x = lib.mkOption {
              type = lib.types.int;
              default = 0;
              description = "Left edge in the logical desktop.";
            };
            y = lib.mkOption {
              type = lib.types.int;
              default = 0;
              description = ''
                Top edge in the logical desktop.

                Worth stating because it is surprising: a portrait panel next to
                a landscape one usually means one of them has a NON-ZERO y, and
                that offset is what makes the cursor cross between them at the
                right height. On arctic the landscape screen sits at y=1120 so
                its bottom edge lines up with the portrait panel's.
              '';
            };
            width = lib.mkOption {
              type = lib.types.int;
              example = 2560;
              description = ''
                The panel's NATIVE mode width, before any rotation.

                Used by the reconciliation unit to know what geometry to expect:
                a 90/270 transform swaps the axes, so a native 2560x1440 panel
                reports 1440x2560 once rotated. Comparing the full geometry
                rather than just the position is what lets the check notice a
                LOST ROTATION, which is the actual failure mode.
              '';
            };
            height = lib.mkOption {
              type = lib.types.int;
              example = 1440;
              description = "The panel's native mode height, before rotation.";
            };

            priority = lib.mkOption {
              type = lib.types.int;
              description = ''
                1 is the primary. This is also what Plasma turns into SCREEN
                NUMBER (priority 1 -> screen 0), which is what the per-screen
                form of `arctic.plasma.theme.wallpaper` indexes.
              '';
            };
            scale = lib.mkOption {
              type = lib.types.float;
              default = 1.0;
              description = "Fractional scaling. 1.0 on arctic; both panels are 1440p.";
            };

            vrrPolicy = lib.mkOption {
              type = lib.types.enum [ "Never" "Automatic" "Always" ];
              default = "Never";
              description = ''
                Adaptive Sync (VRR) policy for this output.

                Default "Never", against KWin's own "Automatic", because VRR
                works by VARYING THE VERTICAL BLANKING INTERVAL at runtime —
                the part of the signal a monitor uses to decide where the
                active image begins. A display that mishandles that shows a
                correctly-sized picture in the WRONG PLACE, and does it
                intermittently, with every software reading still correct.

                Suspected cause of the DP-4 image shift on arctic, recorded
                2026-11-08. The evidence that pointed here: a working boot and
                a broken boot were byte-identical in mode, geometry, rotation,
                HDR, WCG and scale — and the ONLY configuration difference
                between the monitor that fails and the one that never has was
                this policy, Automatic on DP-4 against Never on DP-3.

                SCOPE, AND IT IS A REAL LIMIT: this writes the GREETER's
                config only, like everything else in this module. KWin stores
                the user session's copy in ~/.config/kwinoutputconfig.json,
                which nothing here manages, so the session value has to be set
                once in System Settings -> Display -> Adaptive Sync. Setting it
                here is still worth doing rather than merely tidy: the greeter
                programs the output FIRST at boot, so a bad policy there can
                leave the link in a poor state before login happens at all.

                `kscreen-doctor` has no VRR setting, so neither the CLI nor the
                reconciliation unit can enforce or even report this. Check it
                with:
                    python3 -c 'import json;print([(o["connectorName"],o["vrrPolicy"]) for s in json.load(open("'"$HOME"'/.config/kwinoutputconfig.json")) if s["name"]=="outputs" for o in s["data"]])'
              '';
            };
          };
        }
      );
    };
  };

  config = lib.mkIf (config.arctic.desktop.enable && cfg.enable) {
    assertions = [
      {
        assertion = cfg.outputs != [ ];
        message = "arctic.desktop.displays.enable = true requires at least one entry in .outputs.";
      }
      {
        # Two monitors claiming to be primary is the kind of thing that
        # produces an unexplainable layout three reboots later.
        assertion = lib.length (lib.filter (o: o.priority == 1) cfg.outputs) <= 1;
        message = "arctic.desktop.displays.outputs: at most one output may have priority = 1.";
      }
      {
        assertion =
          lib.length (lib.unique (map (o: o.edidHash) cfg.outputs)) == lib.length cfg.outputs;
        message = "arctic.desktop.displays.outputs: edidHash values must be unique.";
      }
    ];

    # The greeter's KWin reads $HOME/.config/kwinoutputconfig.json, and its HOME
    # is /var/lib/sddm. A SYMLINK into the store rather than a copy, so a rebuild
    # cannot leave a stale layout behind.
    #
    # Consequence, accepted deliberately: the greeter can no longer PERSIST
    # display changes, because the target is read-only. That is the point — the
    # greeter's job here is to apply this layout, not to accumulate its own. It
    # may log a failed write; that is expected and harmless.
    systemd.tmpfiles.rules = [
      "d /var/lib/sddm/.config 0700 sddm sddm - -"
      "L+ /var/lib/sddm/.config/kwinoutputconfig.json - - - - ${greeterConfig}"
    ];
  };
}
