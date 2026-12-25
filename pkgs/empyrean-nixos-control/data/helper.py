"""The only part of Empyrean Control Center that runs as root.

polkit starts it after the normal password prompt. It accepts the fixed verbs
below and nothing else: no shell, no free-form command, no path outside the Nix
store. `python3 -I` ignores the caller's environment and working directory.
"""

import os
import re
import socket
import subprocess
import sys

BIN = "/run/current-system/sw/bin/"
PROFILE = "/nix/var/nix/profiles/system"
SERVICES = {"nix-gc.service", "btrfs-scrub@-.service"}
DRY = False


def fail(message):
    print("empyrean-control-helper: " + message, file=sys.stderr)
    sys.exit(64)


def call(*argv, check=True):
    if DRY:
        print("would run: " + " ".join(argv))
        return 0
    code = subprocess.run(argv, stdin=subprocess.DEVNULL).returncode
    if check and code:
        sys.exit(code)
    return code


def system_path(path):
    pattern = r"/nix/store/[0-9a-z]{32}-nixos-system-" + re.escape(socket.gethostname()) + r"-[A-Za-z0-9_.+-]+"
    if not re.fullmatch(pattern, path):
        fail("not a system built for this computer")
    if not os.path.isfile(path + "/bin/switch-to-configuration") or not os.path.isfile(path + "/nixos-version"):
        fail("that system is not in the Nix store any more")
    if subprocess.run([BIN + "nix-store", "--check-validity", path], capture_output=True).returncode:
        fail("the Nix store does not know that system")
    return path


def switch(path, mode):
    # The same call nixos-rebuild makes: a transient unit, so the switch goes
    # on even if the desktop (and this app with it) restarts halfway.
    call(
        BIN + "systemd-run",
        "-E",
        "LOCALE_ARCHIVE",
        "--collect",
        "--no-ask-password",
        "--pipe",
        "--quiet",
        "--service-type=exec",
        "--unit=nixos-rebuild-switch-to-configuration",
        "--wait",
        path + "/bin/switch-to-configuration",
        mode,
    )


def main(argv):
    global DRY
    if argv and argv[0] == "--dry-run":
        DRY, argv = True, argv[1:]
    if not DRY and os.geteuid() != 0:
        fail("needs root")
    match argv:
        case ["activate", ("switch" | "boot" | "test") as mode, path]:
            path = system_path(path)
            if mode != "test":
                call(BIN + "nix-env", "-p", PROFILE, "--set", path)
            switch(path, mode)
        case ["generation", number] if re.fullmatch(r"[0-9]{1,6}", number):
            link = f"{PROFILE}-{number}-link"
            if not os.path.islink(link):
                fail(f"generation {number} does not exist")
            path = system_path(os.path.realpath(link))
            call(BIN + "nix-env", "-p", PROFILE, "--switch-generation", number)
            switch(path, "switch")
        case ["delete-generation", number] if re.fullmatch(r"[0-9]{1,6}", number):
            link = f"{PROFILE}-{number}-link"
            if not os.path.islink(link):
                fail(f"generation {number} does not exist")
            default, target = os.path.realpath(PROFILE), os.path.realpath(link)
            if os.readlink(PROFILE) == os.path.basename(link):
                fail("that is the system this computer starts with")
            if target == os.path.realpath("/run/current-system") != default:
                fail("that is the system you are running")
            default = system_path(default)
            call(BIN + "nix-env", "-p", PROFILE, "--delete-generations", number)
            # It must leave the boot menu too. The default stays what it was.
            call(default + "/bin/switch-to-configuration", "boot")
        case ["service", name] if name in SERVICES:
            call(BIN + "systemctl", "start", name)
        case ["reset-failed"]:
            call(BIN + "systemctl", "reset-failed")
        case ["emergency-clean"]:
            call(BIN + "nix-collect-garbage", "-d")
            # Deleted generations must leave the boot menu too, or the firmware
            # offers entries whose files are gone.
            call("/run/current-system/bin/switch-to-configuration", "boot")
        case _:
            fail("unknown command")


main(sys.argv[1:])
