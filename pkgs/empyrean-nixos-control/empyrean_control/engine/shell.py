"""Run a fixed command and get its text. Never builds a shell string."""

import os
import subprocess

ENV = {**os.environ, "LC_ALL": "C.UTF-8", "GIT_OPTIONAL_LOCKS": "0", "GIT_TERMINAL_PROMPT": "0"}


def run(*argv, timeout=15, cwd=None):
    """(exit code, stdout, stderr). A missing program or a timeout is code -1, not an exception."""
    try:
        done = subprocess.run(
            [str(a) for a in argv],
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            errors="replace",
            timeout=timeout,
            cwd=cwd,
            env=ENV,
        )
        return done.returncode, done.stdout, done.stderr
    except (OSError, subprocess.TimeoutExpired) as error:
        return -1, "", str(error)


def text(*argv, **options):
    code, out, _ = run(*argv, **options)
    return out.strip() if code == 0 else None
