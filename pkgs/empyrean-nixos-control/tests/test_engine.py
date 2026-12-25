"""The real engine over its real socket, with harmless jobs."""

import asyncio
import inspect
import json
import stat

import pytest

from empyrean_control import paths
from empyrean_control.engine import health, jobs, server


class Client:
    def __init__(self, reader, writer):
        self.reader, self.writer, self.events, self.number = reader, writer, [], 0

    async def ask(self, call, **args):
        self.number += 1
        self.writer.write(json.dumps({"id": self.number, "call": call, "args": args}).encode() + b"\n")
        while True:
            message = await self.next()
            if message.get("id") == self.number:
                return message
            self.events.append(message)

    async def next(self):
        return json.loads(await asyncio.wait_for(self.reader.readline(), 10))

    async def finished(self, ident):
        while True:
            for message in self.events:
                if message.get("event") == "job" and message["data"]["id"] == ident and message["data"]["state"] != "running":
                    return message["data"]
            self.events.append(await self.next())


def with_engine(test):
    async def body(monkeypatch, **fixtures):
        monkeypatch.setattr(health, "everything", lambda: [health.item("x", "health", "X", "ok", "Fine.")])
        engine = server.Engine()
        task = asyncio.create_task(engine.main())
        for _ in range(100):
            if paths.socket_path().exists():
                break
            await asyncio.sleep(0.02)
        client = Client(*await asyncio.open_unix_connection(str(paths.socket_path()), limit=1 << 22))
        try:
            await test(engine, client, monkeypatch, **fixtures)
        finally:
            engine.closing.set()
            await asyncio.wait_for(task, 10)
        assert not paths.socket_path().exists()

    if "tmp_path" in inspect.signature(test).parameters:
        return lambda monkeypatch, tmp_path: asyncio.run(body(monkeypatch, tmp_path=tmp_path))
    return lambda monkeypatch: asyncio.run(body(monkeypatch))


@with_engine
async def test_socket_is_private_and_hello_works(engine, client, monkeypatch):
    assert stat.S_IMODE(paths.socket_path().stat().st_mode) == 0o600
    assert stat.S_IMODE(paths.runtime_dir().stat().st_mode) == 0o700
    reply = await client.ask("hello")
    assert {a["id"] for a in reply["ok"]["actions"]} == set(jobs.ACTIONS)


@with_engine
async def test_bad_requests_get_an_answer_not_a_crash(engine, client, monkeypatch):
    for call, args in (
        ("nope", {}), ("start", {"action": "sh"}), ("start", {}), ("start", {"action": "build", "params": {"x": 1}}),
        ("start", {"action": "trash"}), ("stop", {"id": 99}), ("job", {"id": 99}), ("history", {"seconds": "x"}),
        ("start", {"action": "emergency-clean", "typed": "yes"}), ("compare", {"older": 1, "newer": 2}),
    ):  # fmt: skip
        reply = await client.ask(call, **args)
        assert reply.get("error"), (call, args)
    client.writer.write(b"not json\n[1]\n")
    assert (await client.ask("check"))["ok"] is True


@with_engine
async def test_admin_actions_refuse_without_the_installed_helper(engine, client, monkeypatch):
    for name, action in jobs.ACTIONS.items():
        if action.admin and not action.params:
            reply = await client.ask("start", action=name, typed=action.typed)
            assert "installed app" in reply["error"], name


@with_engine
async def test_job_streams_finishes_and_is_remembered(engine, client, monkeypatch):
    async def script(self, job):
        await self.run(job, "sh", "-c", "echo one; echo two >&2")
        return "Both said."

    monkeypatch.setattr(jobs.Jobs, "do_optimise", script)
    ident = (await client.ask("start", action="optimise"))["ok"]
    job = await client.finished(ident)
    assert (job["state"], job["summary"]) == ("done", "Both said.")
    assert set((await client.ask("job", id=ident))["ok"]["log"]) == {"one", "two"}
    assert (await client.ask("job_history"))["ok"][0]["state"] == "done"


@with_engine
async def test_failure_shows_the_real_error(engine, client, monkeypatch):
    async def script(self, job):
        await self.run(job, "sh", "-c", "echo 'error: no space left'; echo cleanup; exit 3")

    monkeypatch.setattr(jobs.Jobs, "do_optimise", script)
    job = await client.finished((await client.ask("start", action="optimise"))["ok"])
    assert (job["state"], job["summary"]) == ("failed", "error: no space left")


@with_engine
async def test_one_system_job_at_a_time_and_stop(engine, client, monkeypatch):
    async def script(self, job):
        await self.run(job, "sleep", "60")

    monkeypatch.setattr(jobs.Jobs, "do_optimise", script)
    ident = (await client.ask("start", action="optimise"))["ok"]
    assert "still running" in (await client.ask("start", action="build"))["error"]
    await asyncio.sleep(0.2)
    assert (await client.ask("stop", id=ident))["ok"]
    assert (await client.finished(ident))["state"] == "stopped"


@with_engine
async def test_exit_codes_of_a_real_admin_process(engine, client, monkeypatch, tmp_path):
    """Nothing between the exit code and the message is faked: on 2026-12-24 a clean apply (exit 0) said "failed"."""
    path = "/nix/store/" + "a" * 32 + "-nixos-system-testhost-1"
    fake = tmp_path / "pkexec"
    monkeypatch.setattr(jobs, "PKEXEC", str(fake))
    monkeypatch.setenv("EMPYREAN_CONTROL_HELPER", "/helper")
    monkeypatch.setattr(jobs.nixos, "resolve", lambda p: path if str(p) == "/run/current-system" else "old")
    for code, action, params, state in [
        (0, "apply", {}, "done"), (0, "try", {}, "done"), (0, "boot", {}, "done"), (0, "generation", {"number": 7}, "done"),
        (0, "clean", {}, "done"), (4, "apply", {}, "warning"), (4, "generation", {"number": 7}, "warning"),
        (4, "clean", {}, "failed"), (1, "apply", {}, "failed"), (126, "apply", {}, "failed"), (127, "clean", {}, "failed"),
    ]:  # fmt: skip
        fake.write_text(f"#!/bin/sh\necho doing it\nexit {code}\n")
        fake.chmod(0o755)
        engine.jobs.candidate = {"path": path, "built": 0, "against": "", "changes": {}}
        job = await client.finished((await client.ask("start", action=action, params=params))["ok"])
        assert job["state"] == state, (code, action, job["summary"])


@with_engine
async def test_a_switch_with_warnings_is_not_called_failed(engine, client, monkeypatch):
    """The 2026-12-23 case: exit 4, but the new system IS running."""
    path = "/nix/store/" + "a" * 32 + "-nixos-system-testhost-1"
    engine.jobs.candidate = {"path": path, "built": 0, "against": "", "changes": {}}
    monkeypatch.setenv("EMPYREAN_CONTROL_HELPER", "/helper")
    monkeypatch.setattr(jobs.nixos, "resolve", lambda p: path if str(p) == "/run/current-system" else "old")
    code = 4

    async def fake(self, job, *argv, **options):
        self.say(job, "warning: user activation for arctic failed")
        return code, ""

    monkeypatch.setattr(jobs.Jobs, "run", fake)
    job = await client.finished((await client.ask("start", action="apply"))["ok"])
    assert job["state"] == "warning" and job["summary"].startswith("Applied, with a warning")

    engine.jobs.candidate = {"path": path, "built": 0, "against": "", "changes": {}}
    code = 126  # password prompt closed
    client.events.clear()
    job = await client.finished((await client.ask("start", action="apply"))["ok"])
    assert job["state"] == "failed" and "Nothing was changed" in job["summary"]


@with_engine
async def test_a_switch_that_dies_halfway_says_what_starts_next(engine, client, monkeypatch):
    """The helper sets the boot default first, so "failed" alone would hide that it moved."""
    path = "/nix/store/" + "a" * 32 + "-nixos-system-testhost-1"
    engine.jobs.candidate = {"path": path, "built": 0, "against": "", "changes": {}}
    monkeypatch.setenv("EMPYREAN_CONTROL_HELPER", "/helper")
    monkeypatch.setattr(jobs.nixos, "resolve", lambda p: "old" if str(p) == "/run/current-system" else path)

    async def fake(self, job, *argv, **options):
        raise jobs.Failed("error: it broke.")

    monkeypatch.setattr(jobs.Jobs, "run", fake)
    job = await client.finished((await client.ask("start", action="apply"))["ok"])
    assert job["state"] == "failed" and "already the boot default" in job["summary"]


@with_engine
async def test_samples_arrive_when_watching(engine, client, monkeypatch):
    await client.ask("watch", on=True)
    for _ in range(20):
        message = await client.next()
        if message.get("event") == "live":
            assert 0 <= message["data"]["cpu"]["pct"] <= 100
            return
    pytest.fail("no live sample")
