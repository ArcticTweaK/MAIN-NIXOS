"""empyrean-control [--hidden] | status | engine"""

import json
import os
import socket
import sys

from . import APP_NAME, __version__, paths

MARKS = {"ok": "✔", "note": "·", "warn": "⚠", "bad": "✘", "unknown": "?"}


def ask(call, **args):
    with socket.socket(socket.AF_UNIX) as link:
        link.settimeout(20)
        link.connect(str(paths.socket_path()))
        stream = link.makefile("rwb")
        stream.write(json.dumps({"id": 1, "call": call, "args": args}).encode() + b"\n")
        stream.flush()
        for line in stream:
            message = json.loads(line)
            if message.get("id") == 1:
                if "error" in message:
                    raise SystemExit(message["error"])
                return message["ok"]
    raise SystemExit("The engine closed the connection.")


def status():
    try:
        data = ask("hello")
    except OSError:
        print("The engine is not running. Start it with: systemctl --user start empyrean-control-engine")
        return 1
    live = data["live"]
    if live:
        gib = 1024**3
        memory, gpu = live["mem"], live["gpu"]
        print(f"CPU {live['cpu']['pct']:.0f}%  ·  memory {memory['used'] / gib:.1f} of {memory['total'] / gib:.0f} GiB", end="")
        print(f"  ·  GPU {gpu['pct']}% at {gpu['temp']} °C" if gpu else "")
    for row in data["health"]["rows"]:
        print(f"{MARKS[row['state']]} {row['title']}: {row['detail']}")
    return 0


def main():
    arguments = sys.argv[1:]
    match arguments:
        case ["engine"]:
            from .engine.server import main as engine

            return engine()
        case ["status"]:
            return status()
        case ["--version"]:
            print(APP_NAME, __version__)
        case [] | ["--hidden"]:
            if os.getuid() == 0:
                raise SystemExit("Do not run this as root. It asks for your password when it needs to.")
            from .ui.app import main as window

            return window(hidden=bool(arguments))
        case _:
            print(__doc__)
            return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
