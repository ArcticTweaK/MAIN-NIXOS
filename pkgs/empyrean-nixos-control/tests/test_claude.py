"""The chat, against a stand-in for Claude Code that speaks the same lines."""

import asyncio
import json
import sys

import pytest
from empyrean_control import paths
from empyrean_control.engine import claude
from empyrean_control.engine.jobs import Refused

SESSION = "11111111-2222-3333-4444-555555555555"
FAKE = """#!%s
import json, sys
def out(**m): print(json.dumps(m), flush=True)
def words(t):
    out(type="stream_event", event={"type": "message_start"})
    out(type="stream_event", event={"type": "content_block_start", "index": 0, "content_block": {"type": "text", "text": ""}})
    for bit in t.split(" "):
        out(type="stream_event", event={"type": "content_block_delta", "index": 0, "delta": {"type": "text_delta", "text": bit + " "}})
S = "%s"
for line in sys.stdin:
    m = json.loads(line)
    if m["type"] == "control_request":
        out(type="result", is_error=True, result="interrupted", session_id=S); continue
    if m["type"] == "control_response":
        r = m["response"]["response"]
        out(type="user", message={"content": [{"type": "tool_result", "tool_use_id": "t1", "content": "ran", "is_error": r["behavior"] == "deny"}]})
        words(json.dumps(r)); out(type="result", is_error=False, result="", session_id=S); continue
    text = m["message"]["content"][-1]["text"]
    out(type="system", subtype="init", session_id=S, model="fake")
    if text == "args": words(json.dumps(sys.argv)); out(type="result", is_error=False, result="")
    elif text == "login": out(type="result", is_error=True, result="Not logged in. Please run /login")
    elif text == "crash": sys.stderr.write("it broke"); sys.exit(3)
    elif text == "wait": words("starting")
    else:
        call = {"type": "tool_use", "id": "t1", "name": "Bash", "input": {"command": "rm x", "description": "Remove x"}}
        out(type="assistant", message={"content": [call]})
        out(type="control_request", request_id="q1", request={"subtype": "can_use_tool", "tool_name": "Bash", "input": call["input"],
            "permission_suggestions": [{"type": "addRules", "rules": [{"toolName": "Bash", "ruleContent": "rm x"}], "destination": "localSettings"},
                                       {"type": "setMode", "mode": "acceptEdits", "destination": "session"}]})
""" % (sys.executable, SESSION)


@pytest.fixture
def chat(tmp_path, monkeypatch):
    program = tmp_path / "claude"
    program.write_text(FAKE)
    program.chmod(0o755)
    monkeypatch.setattr(claude.shutil, "which", lambda name: str(program))
    monkeypatch.setenv("EMPYREAN_CONTROL_DATA", str(tmp_path / "data"))
    monkeypatch.setenv("EMPYREAN_CONTROL_FLAKE", str(tmp_path / "flake"))
    monkeypatch.setenv("EMPYREAN_CONTROL_PROJECT", str(tmp_path / "project"))
    (tmp_path / "flake").mkdir()
    events = []
    made = claude.Chat(lambda *e: events.append(json.loads(json.dumps(e))), lambda *_: None, pages=["Home (x)"], topics=["now"])
    made.events = events
    return made


async def until(test):
    for _ in range(500):
        if test():
            return
        await asyncio.sleep(0.01)
    raise AssertionError("it never happened")


def play(steps):
    asyncio.run(asyncio.wait_for(steps(), 20))


def test_a_question_waits_and_allow_for_this_chat_stays_in_the_chat(chat):
    async def steps():
        await chat.say("do it")
        await until(lambda: chat.asks)
        ask = chat.state()["ask"]
        assert ask["detail"] == "rm x" and ask["rule"] == "Bash rm x"
        with pytest.raises(Refused):
            await chat.say("again")  # one thing at a time
        with pytest.raises(Refused):
            chat.answer("other", True)
        chat.answer("q1", True, lasting=True)
        await until(lambda: not chat.busy)
        said = json.loads(chat.items[-1]["text"])
        # never Claude's settings file, and a command never turns on "edit freely"
        assert [(p["type"], p["destination"]) for p in said["updatedPermissions"]] == [("addRules", "session")]
        assert chat.items[1]["state"] == "done"
        chat.close()

    play(steps)


def test_no_means_no(chat):
    async def steps():
        await chat.say("do it")
        await until(lambda: chat.asks)
        chat.answer("q1", False)
        await until(lambda: not chat.busy)
        assert json.loads(chat.items[-1]["text"])["behavior"] == "deny" and chat.items[1]["state"] == "failed"
        chat.close()

    play(steps)


def test_a_chat_is_kept_and_goes_on_with_other_settings(chat):
    async def steps():
        await chat.say("args")
        await until(lambda: not chat.busy)
        first = json.loads(chat.items[-1]["text"])
        assert "--resume" not in first and first[first.index("--permission-mode") + 1] == "manual"
        chat.set("effort", "low")
        await chat.say("args")
        await until(lambda: not chat.busy)
        second = json.loads(chat.items[-1]["text"])
        assert second[second.index("--resume") + 1] == SESSION and second[second.index("--effort") + 1] == "low"
        chat.open()
        assert not chat.items and chat.list()[0]["title"] == "args"
        chat.open(SESSION)
        assert len(chat.items) == 4 and chat.file(SESSION).stat().st_mode & 0o077 == 0
        assert chat.forget(SESSION) == [] and not chat.items
        for bad in ("../x", "", "a" * 36 + "/"):
            with pytest.raises(Refused):
                chat.file(bad)
        for key, value in (("mode", "bypassPermissions"), ("model", "--x"), ("items", "")):
            with pytest.raises(Refused):
                chat.set(key, value)

    play(steps)


def test_stop_crash_and_signed_out(chat):
    async def steps():
        await chat.say("wait")
        await until(lambda: chat.items[-1]["text"].startswith("starting"))
        chat.stop()
        await until(lambda: not chat.busy)
        assert chat.items[-1]["text"] == "Stopped." and not chat.signin
        await chat.say("crash")
        await until(lambda: not chat.busy)
        assert chat.items[-1] | {"n": 0} == {"n": 0, "kind": "error", "text": "it broke"}
        await chat.say("login")
        await until(lambda: not chat.busy)
        assert chat.signin
        chat.close()

    play(steps)


def test_a_changed_config_asks_for_a_build(chat):
    async def steps():
        await chat.say("do it")
        await until(lambda: chat.asks)
        (paths.flake_dir() / "flake.nix").write_text("{ }")
        chat.answer("q1", True)
        await until(lambda: chat.touched)
        chat.close()

    play(steps)


def test_what_claude_is_told(chat):
    told = chat.brief()
    assert str(paths.flake_dir()) in told and "empyrean-control look" in told and "Home (x)" in told
    assert claude.describe("Edit", {"file_path": str(paths.flake_dir() / "a.nix"), "old_string": "x", "new_string": "y"}) == ("Edit a.nix", "- x\n+ y")


def test_models_carry_their_version(chat):
    names = {m["key"]: m["text"] for m in chat.state()["models"]}
    assert names["claude-opus-5-6"] == "Opus 5.6" and names[""] == "Usual model"
    assert claude.model_name("claude-haiku-4-5-20251001") == "Haiku 4.5" and claude.model_name("odd") == "odd"
    chat.know([{"value": "default", "resolvedModel": "claude-opus-5-5", "description": "Opus 5.5 \u00b7 For complex work"}, {"value": "x"}])
    rows = chat.state()["models"]
    assert rows[0]["text"] == "Usual model (Opus 5.5)" and rows[-1] == {"key": "claude-opus-5-5", "text": "Opus 5.5", "about": "For complex work"}
    chat.set("model", "claude-opus-5-5")
    assert "claude-opus-5-5" in chat.command()


def test_an_old_choice_becomes_the_newest_version(chat):
    (paths.data_dir() / "claude.json").write_text('{"model": "opus"}')
    assert claude.Chat(lambda *_: None, lambda *_: None).settings["model"] == "claude-opus-5-6"


def test_models_are_learned_without_a_message(chat, tmp_path):
    (tmp_path / "claude").write_text("""#!%s
import json, sys
asked = json.loads(sys.stdin.readline())
assert asked["request"]["subtype"] == "initialize"
print(json.dumps({"type": "control_response", "response": {"response": {"models": [{"value": "new", "resolvedModel": "claude-opus-6", "description": "Opus 6"}]}}}), flush=True)
sys.stdin.read()
""" % sys.executable)
    play(chat.learn)
    assert chat.models["claude-opus-6"] == ""


def test_look_only_reads():
    from empyrean_control.engine.server import LOOK, Engine

    assert all(hasattr(Engine, "call_" + name) for name in LOOK)
    assert not set(LOOK) & {"start", "stop", "say", "chat_answer", "chat_set", "watch", "check"}
