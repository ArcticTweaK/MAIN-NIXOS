"""Long-term history in one small SQLite file.

One row per minute for the machine (kept 90 days, about 130,000 rows) and one
row per app per five minutes (kept 30 days). Older rows are dropped daily.
"""

import sqlite3
import time

MACHINE = ("cpu", "cpu_temp", "mem", "gpu", "gpu_temp", "vram", "down", "up")
KEEP_MACHINE = 90 * 86400
KEEP_APPS = 30 * 86400
APP_BUCKET = 300


def flatten(sample):
    gpu = sample.get("gpu") or {}
    return {
        "cpu": sample["cpu"]["pct"],
        "cpu_temp": sample["cpu"]["temp"],
        "mem": sample["mem"]["used"],
        "gpu": gpu.get("pct"),
        "gpu_temp": gpu.get("temp"),
        "vram": gpu.get("vram_used"),
        "down": sample["net"]["down"],
        "up": sample["net"]["up"],
    }


class History:
    def __init__(self, path):
        self.db = sqlite3.connect(path)
        self.db.executescript(
            f"""
            PRAGMA journal_mode = WAL;
            PRAGMA synchronous = NORMAL;
            CREATE TABLE IF NOT EXISTS machine (t INTEGER PRIMARY KEY, {", ".join(c + " REAL" for c in MACHINE)});
            CREATE TABLE IF NOT EXISTS apps (
                t INTEGER, name TEXT, cpu REAL, mem REAL, vram REAL, seconds REAL, icon TEXT,
                PRIMARY KEY (t, name)) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS jobs (
                id INTEGER PRIMARY KEY, action TEXT, title TEXT, started REAL, ended REAL, state TEXT, summary TEXT);
            """
        )
        self.minute = None
        self.pending = []
        self.bucket = None
        self.apps = {}

    def add(self, sample):
        minute = int(sample["t"] // 60 * 60)
        if self.minute is not None and minute != self.minute:
            self.flush_minute()
        self.minute = minute
        self.pending.append(flatten(sample))

    def flush_minute(self):
        if not self.pending:
            return
        row = [self.minute]
        for column in MACHINE:
            values = [p[column] for p in self.pending if p[column] is not None]
            row.append(sum(values) / len(values) if values else None)
        with self.db:
            self.db.execute(f"INSERT OR REPLACE INTO machine VALUES ({','.join('?' * len(row))})", row)
        self.pending = []

    def add_apps(self, apps, seconds, now=None):
        bucket = int((time.time() if now is None else now) // APP_BUCKET * APP_BUCKET)
        if self.bucket is not None and bucket != self.bucket:
            self.flush_apps()
        self.bucket = bucket
        for app in apps:
            total = self.apps.setdefault(app["name"], [0.0, 0.0, 0.0, 0.0, app["icon"]])
            total[0] += app["cpu"] * seconds
            total[1] += app["mem"] * seconds
            total[2] += app["vram"] * seconds
            total[3] += seconds

    def flush_apps(self):
        rows = [
            (self.bucket, name, cpu / secs, mem / secs, vram / secs, min(secs, APP_BUCKET), icon)
            for name, (cpu, mem, vram, secs, icon) in self.apps.items()
            if secs > 0
        ]
        with self.db:
            self.db.executemany("INSERT OR REPLACE INTO apps VALUES (?,?,?,?,?,?,?)", rows)
        self.apps = {}

    def series(self, seconds, points=240, now=None):
        """Columns, not rows: what a graph wants."""
        now = time.time() if now is None else now
        step = max(60, int(seconds / points // 60 * 60) or 60)
        columns = ", ".join(f"avg({c})" for c in MACHINE)
        rows = self.db.execute(
            f"SELECT t / {step} * {step} AS slot, {columns} FROM machine WHERE t >= ? GROUP BY slot ORDER BY slot",
            (now - seconds,),
        ).fetchall()
        result = {"t": [r[0] for r in rows], "step": step, "from": now - seconds, "to": now}
        for index, column in enumerate(MACHINE, 1):
            result[column] = [r[index] for r in rows]
        return result

    def top_apps(self, seconds, now=None):
        now = time.time() if now is None else now
        rows = self.db.execute(
            """SELECT name, max(icon), sum(cpu * seconds) / ?, sum(mem * seconds) / sum(seconds), max(mem), sum(seconds)
               FROM apps WHERE t >= ? GROUP BY name ORDER BY 3 DESC LIMIT 40""",
            (max(1, seconds), now - seconds),
        ).fetchall()
        return [
            {"name": n, "icon": i or "", "cpu": c, "mem": m, "peak": p, "seconds": s} for n, i, c, m, p, s in rows
        ]

    def job_started(self, action, title):
        with self.db:
            return self.db.execute(
                "INSERT INTO jobs (action, title, started, state) VALUES (?,?,?,'running')", (action, title, time.time())
            ).lastrowid

    def job_ended(self, ident, state, summary):
        with self.db:
            self.db.execute(
                "UPDATE jobs SET ended = ?, state = ?, summary = ? WHERE id = ?", (time.time(), state, summary, ident)
            )

    def jobs(self, limit=30):
        rows = self.db.execute(
            "SELECT id, action, title, started, ended, state, summary FROM jobs ORDER BY id DESC LIMIT ?", (limit,)
        )
        names = ("id", "action", "title", "started", "ended", "state", "summary")
        return [dict(zip(names, row, strict=True)) for row in rows]

    def tidy(self, now=None):
        now = time.time() if now is None else now
        with self.db:
            self.db.execute("DELETE FROM machine WHERE t < ?", (now - KEEP_MACHINE,))
            self.db.execute("DELETE FROM apps WHERE t < ?", (now - KEEP_APPS,))
            self.db.execute("DELETE FROM jobs WHERE id <= (SELECT max(id) FROM jobs) - 500")
            # A job that was running when the engine died did not finish.
            self.db.execute("UPDATE jobs SET state = 'stopped' WHERE state = 'running' AND started < ?", (now - 86400,))

    def close(self):
        self.flush_minute()
        self.flush_apps()
        self.db.close()
