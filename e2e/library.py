#!/usr/bin/env -S python3 -u
"""Checks the C library as another language sees it. Give it the path of libcomputer_use.dylib.

It opens and uses Calculator, so run it in a virtual machine or on a Mac nobody is using."""

import os
import pathlib
import sys
import threading
import time

os.environ["COMPUTER_USE_LIBRARY"] = os.path.abspath(sys.argv[1])
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent / "examples" / "python"))
import computer_use  # noqa: E402  (it needs the library's path first)

BUSY, MISUSE = -1, -2


def fails_with(status, what):
    try:
        what()
    except RuntimeError as problem:
        assert str(status) in str(problem), problem
    else:
        raise AssertionError(f"it did not fail with {status}")


names = [tool["name"] for tool in computer_use.tools()["tools"]]
assert names == ["windows", "open", "view", "act", "look", "script"], names
assert "act" not in [tool["name"] for tool in computer_use.tools(computer_use.READ)["tools"]]
fails_with(MISUSE, lambda: computer_use.Session("Check", mode=9))

with computer_use.Session("Check") as mac:
    assert not mac.call("open", app="Calculator").refused
    mac.call("act", steps=[{"do": "press", "key": "Escape"}, {"do": "type", "text": "7*6="}])
    sums = mac.call("view", read=True).text
    assert "42" in sums, sums
    assert mac.call("look").jpeg.startswith(b"\xff\xd8")
    assert mac.call("fly").refused

    # From another thread, a session in use is busy, and a stop reaches it.
    seen = []

    def interrupt():
        time.sleep(1)
        try:
            mac.call("windows")
        except RuntimeError as problem:
            seen.append(str(problem))
        computer_use.stop()

    other = threading.Thread(target=interrupt)
    other.start()
    start = time.time()
    stopped = mac.call("act", steps=[{"do": "wait", "seconds": 20}])
    other.join()
    assert time.time() - start < 5 and "topped" in stopped.text, stopped.text
    assert len(seen) == 1 and str(BUSY) in seen[0], seen
    assert mac.call("windows").refused
    computer_use.go_on()
    assert not mac.call("windows").refused

fails_with(MISUSE, lambda: mac.call("windows"))
print("ok      library")
