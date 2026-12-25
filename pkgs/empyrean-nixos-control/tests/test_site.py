"""The EMPYREAN pages: who may read them, and reloading on save."""

import http.client
import os
import socket

import pytest
from empyrean_control.engine import site


@pytest.fixture
def pages(tmp_path, monkeypatch):
    root = tmp_path / "project"
    (root / "1-run").mkdir(parents=True)
    (root / "1-run/day.html").write_text("<title>The Day &amp; Card — Empyrean</title><body>hi</body>")
    (root / ".secret").write_text("no")
    (tmp_path / "outside.txt").write_text("no")
    (root / "way-out.txt").symlink_to(tmp_path / "outside.txt")
    with socket.socket() as free:
        free.bind(("127.0.0.1", 0))
        port = free.getsockname()[1]
    monkeypatch.setenv("EMPYREAN_CONTROL_PROJECT", str(root))
    monkeypatch.setenv("EMPYREAN_CONTROL_PORT", str(port))
    monkeypatch.setenv("EMPYREAN_CONTROL_DATA", str(tmp_path / "data"))
    made = site.Site()
    made.port, made.root = port, root
    yield made
    made.stop()


def get(port, path, **headers):
    link = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
    link.request("GET", path, headers=headers)
    answer = link.getresponse()
    return answer.status, answer.read().decode()


def test_serving(pages):
    assert pages.state()["mode"] == "off"
    now = pages.switch(True)
    page = now["groups"][0]["pages"][0]
    assert now["mode"] == "app" and page["title"] == "The Day & Card"
    # Five Server says localhost too; another name would hide the marks kept in the browser
    assert page["url"] == f"http://localhost:{pages.port}/1-run/day.html"
    status, text = get(pages.port, "/1-run/day.html")
    assert status == 200 and "hi" in text and site.LIVE in text
    assert pages.switch(False)["mode"] == "off"


def test_what_it_refuses(pages, monkeypatch):
    pages.switch(True)
    assert get(pages.port, "/.secret")[0] == 403
    assert get(pages.port, "/way-out.txt")[0] == 403
    assert get(pages.port, "/%2e%2e/outside.txt")[0] == 404
    assert get(pages.port, "/1-run/day.html", Host="evil.example")[0] == 403
    monkeypatch.setattr(site, "owner", lambda *_: os.getuid() + 1)  # another account on this computer
    assert get(pages.port, "/1-run/day.html")[0] == 403


def test_a_save_reloads(pages):
    pages.switch(True)
    link = http.client.HTTPConnection("127.0.0.1", pages.port, timeout=8)
    link.request("GET", site.LIVE)
    answer = link.getresponse()
    (pages.root / "1-run/day.html").write_text("<body>new</body>")
    assert answer.readline() == b"data: saved\n"


def test_leaves_five_server_alone_and_takes_over_after(pages):
    five = site.Server(pages.root, pages.port)
    import threading

    threading.Thread(target=five.serve_forever, daemon=True).start()
    assert pages.switch(True)["mode"] == "five" and pages.server is None
    five.shutdown()
    five.server_close()
    assert pages.state()["mode"] == "app"
