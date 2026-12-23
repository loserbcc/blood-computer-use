#!/usr/bin/env -S python3 -u
"""Uses the fixture app through the real program and compares what the app got with what it was told.

    e2e/check.py PROGRAM [NAME...]

Needs a Mac nobody is working at, such as a VM, where the terminal has Accessibility and Screen Recording.
The fixture app has to be in an Applications folder (e2e/build.sh ~/Applications).
"""

import base64
import json
import pathlib
import subprocess
import sys
import threading
import time

APP = "Computer Use Fixture"
LOG = pathlib.Path("/tmp/computer-use-fixture.log")
LETTER = pathlib.Path("/tmp/computer-use-letter.txt")
PROGRAM = sys.argv[1]


class Tools:
    """The program, answering one line of JSON with another."""

    def __init__(self, mode="full"):
        self.process = subprocess.Popen([PROGRAM, "run", "--mode", mode], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)

    def __call__(self, tool, **given):
        self.process.stdin.write(json.dumps({"tool": tool, "given": given}) + "\n")
        self.process.stdin.flush()
        return json.loads(self.process.stdout.readline())

    def act(self, *steps, **given):
        return self("act", window=APP, steps=list(steps), **given)["text"]

    def close(self):
        self.process.stdin.close()
        self.process.wait(10)


class Client:
    """An MCP client."""

    def __init__(self, mode="full"):
        self.process = subprocess.Popen([PROGRAM, "mcp", "--mode", mode], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)

    def send(self, **message):
        self.process.stdin.write(json.dumps({"jsonrpc": "2.0", **message}) + "\n")
        self.process.stdin.flush()

    def ask(self, id, method, params):
        self.send(id=id, method=method, params=params)
        return json.loads(self.process.stdout.readline())

    def close(self):
        self.process.stdin.close()
        self.process.wait(10)


MODERN = {"io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientCapabilities": {}, "io.modelcontextprotocol/clientInfo": {"name": "check", "version": "1"}}


def run_script(code, language="JavaScript"):
    return subprocess.run(["osascript", "-l", language, "-e", code], capture_output=True, text=True, timeout=30).stdout.strip()


def person():
    """Where the person's pointer is, and which app is in front."""
    return run_script("ObjC.import('AppKit'); const at = $.NSEvent.mouseLocation; [Math.round(at.x), Math.round(at.y), $.NSWorkspace.sharedWorkspace.frontmostApplication.localizedName.js].join()")


def person_presses_a(times):
    """As their own keyboard does, for whatever has it."""
    run_script("""ObjC.import('CoreGraphics');
        for (let n = 0; n < %d; n++) for (const isDown of [true, false]) {
            $.CGEventPost($.kCGHIDEventTap, $.CGEventCreateKeyboardEvent($(), 0, isDown));
            delay(0.02);
        }""" % times)


def quit_app():
    subprocess.run(["pkill", "-x", "Fixture"])
    while subprocess.run(["pgrep", "-x", "Fixture"], capture_output=True).returncode == 0:
        time.sleep(0.05)


def told():
    return LOG.read_text().splitlines()


def got(lines, wanted):
    """Waits a moment for the app to have been told all of `wanted`, in that order, after the first `lines` lines."""
    end = time.time() + 3
    while True:
        rest = iter(told()[lines:])
        if all(any(want == line for line in rest) for want in wanted):
            return
        assert time.time() < end, f"wanted {wanted}, and the app got {told()[lines:]}"
        time.sleep(0.05)


def contains(text, *wanted):
    for words in wanted:
        assert words in text, f"no {words!r} in:\n{text}"


def button(name, **more):
    return {"do": "click", "role": "button", "name": name, **more}


# The checks. Each starts with the fixture's window open.


def check_buttons(tools, start):
    contains(tools.act(button("Count"), button("Count")), "1. clicked “Count”", "+   - text", "Counted 2")
    got(start, ["counted 1", "counted 2"])
    contains(tools.act(button("Dimmed"), button("Send")), "1. not done", "dimmed", "The 1 after it were not tried.")
    assert "pressed Send" not in told()[start:]


def check_typing(tools, start):
    name = {"role": "textbox", "name": "Name"}
    contains(tools.act({"do": "type", **name, "text": "Zoë 🌍", "submit": True}), "typed into “Name” and pressed Return", "Zoë 🌍")
    got(start, ["entered Zoë 🌍"])
    contains(tools.act({"do": "type", **name, "text": "Dr ", "where": "prepend"}, {"do": "type", **name, "text": "!", "where": "append"}), "Dr Zoë 🌍!")
    contains(tools.act({"do": "type", "name": "Notes", "text": "one\ntwo"}, {"do": "type", "name": "Notes", "text": "\nthree", "where": "append"}, read=True), "one\ntwo\nthree")
    contains(tools.act({"do": "press", "key": "cmd+a", "name": "Notes"}, {"do": "press", "key": "Backspace"}, {"do": "type", "text": "keys"}, find=["Notes"]), '"keys"')
    said = tools.act({"do": "type", "name": "Password", "text": "hunter2"})
    contains(said, "typed into “Password”")
    assert "hunter2" not in said and "hunter2" not in tools("view", window=APP)["text"]


def check_choices(tools, start):
    contains(tools.act({"do": "click", "name": "Agree"}), "now on", "[on]")
    contains(tools.act({"do": "choose", "name": "Size", "choice": "large"}), "chose “large” in “Size”", 'popup "Size"', '"Large"')
    contains(tools.act({"do": "choose", "name": "Size", "choice": "huge"}), "has no “huge”", "Medium")
    contains(tools.act({"do": "choose", "role": "combobox", "name": "City", "choice": "Lima"}), '"Lima"')
    contains(tools.act({"do": "increment", "name": "Volume", "times": 2}, {"do": "increment", "name": "Copies"}), "incremented “Volume”")
    contains(tools.act({"do": "click", "name": "Details"}), "All the details")
    got(start, ["Agree on", "size Large", "Volume 6", "Volume 7", "Copies 1"])


def check_lists(tools, start):
    assert "Row 150" not in tools("view", window=APP)["text"]
    contains(tools("view", window=APP, find=["row 150"])["text"], 'row "Row 150"')
    tools.act({"do": "click", "role": "row", "name": "Row 150"})
    got(start, ["selected 150"])
    contains(tools.act({"do": "scroll", "name": "Rows", "to": "bottom"}), "0.0 after", 'row "Row 200"')
    contains(tools.act({"do": "scroll", "name": "Rows", "to": "top"}), "scrolled; 0.0 screens before", 'row "Row 1"')
    contains(tools.act({"do": "scroll", "name": "Rows", "direction": "up"}), "at the end already")
    contains(tools.act({"do": "scroll", "name": "Rows"}), "scrolled; 0.8 screens before")
    tools.act({"do": "scroll", "name": "Rows", "to": "top"}, {"do": "double_click", "role": "row", "name": "Row 3"})
    got(start, ["selected 3", "opened 3"])


def check_menus(tools, start):
    contains(tools("view", window=APP, menu="*")["text"], "File", "Edit")
    contains(tools("view", window=APP, menu="File")["text"], "Save", "PNG")
    contains(tools.act({"do": "menu", "path": "File > Export > PNG"}, {"do": "press", "key": "cmd+s"}), "chose File > Export > PNG", "2. pressed cmd+s")
    got(start, ["menu PNG", "menu Save"])
    contains(tools.act({"do": "menu", "path": "File > Export > GIF"}), "There is no “GIF” there")
    contains(tools.act({"do": "right_click", "role": "button", "name": "Count"}, {"do": "click", "role": "menuitem", "name": "Reset"}), "opened the menu of “Count”")
    got(start, ["menu Reset"])


def check_popovers(tools, start):
    """A popover is a window of its own, and closes when the one below it is clicked."""
    tools.act({"do": "click", "role": "button", "name": "New Event"}, {"do": "click", "role": "textbox", "name": "Location"})
    contains(tools.act({"do": "type", "text": "Ferry Building"}), "typed 14 characters")
    contains(tools("view", window=APP)["text"], 'textbox "Location"', "Ferry Building")
    contains(tools.act({"do": "click", "role": "textbox", "name": "Name"}), 'gone: textbox "Location"')


def check_dates(tools, start):
    """A date is read and set whole, however it is written and whichever parts of it the field shows."""
    contains(tools.act({"do": "click", "role": "button", "name": "New Event"}), 'date "Day"', "2026-03-14", 'date "Time"', "09:00")
    day, time = {"do": "type", "role": "date", "name": "Day"}, {"do": "type", "role": "date", "name": "Time"}
    contains(tools.act({**time, "text": "12:00"}, {**day, "text": "2026-12-27"}), "which is now “12:00”", "which is now “2026-12-27”")
    contains(tools.act({**time, "text": "1:30 PM"}, {**day, "text": "June 5, 2027"}), "which is now “13:30”", "which is now “2027-06-05”")
    contains(tools.act({**time, "text": "2026-12-27"}), "takes a time, such as 12:00")
    contains(tools.act({**day, "text": "soon"}), "takes a date, such as 2026-12-27")
    tools.act({"do": "click", "role": "textbox", "name": "Name"})


def check_letter(tools, start):
    """The person goes on writing while the used app has a menu open, which would take the keyboard."""
    contains(tools.act({"do": "right_click", "role": "button", "name": "Count"}), "opened the menu of “Count”")
    person_presses_a(times=10)
    contains(tools.act({"do": "click", "role": "menuitem", "name": "Reset"}), "clicked “Reset”")
    got(start, ["menu Reset"])
    contains(tools("view", window="TextEdit", read=True)["text"], "a" * 10)


def check_canvas(tools, start):
    """What accessibility knows nothing of is used by its places in a picture."""
    tools.act({"do": "click", "at": [500, 400]}, {"do": "double_click", "at": [510, 410]}, {"do": "right_click", "at": [520, 420]})
    got(start, ["canvas down1 500,400", "canvas up 500,400", "canvas down1 510,410", "canvas down2 510,410", "canvas right 520,420"])
    tools.act({"do": "drag", "at": [400, 300], "to": {"at": [600, 500]}})
    got(start, ["canvas down1 400,300", "canvas drag 500,400", "canvas up 600,500"])
    tools.act({"do": "scroll", "at": [500, 400], "amount": 0.5}, {"do": "click", "at": [500, 400]}, {"do": "press", "key": "j"})
    got(start, ["canvas wheel down", "canvas key j"])
    # An app that listens for keys itself hears each of them.
    tools.act({"do": "type", "text": "7*é="})
    got(start, [f"canvas key {letter}" for letter in "7*é="])


def check_waiting(tools, start):
    contains(tools.act(button("Later"), {"do": "wait", "text": "Ready now"}), "2. waited", "Ready now")
    contains(tools.act({"do": "wait", "text": "Never", "seconds": 0.5}), "It did not come about in 0.5 seconds")


def check_windows(tools, start):
    said = tools.act(button("New Window"))
    contains(said, "Opened w", "“Second”")
    second = said.split("Opened ")[1].split(" ")[0]
    contains(tools("act", window=second, steps=[{"do": "window", "op": "move", "at": [300, 300]}, button("Done")])["text"], "1. window: move", "The window closed.")
    contains(tools.act({"do": "window", "op": "resize", "size": [800, 640]}), "(800×640)")
    contains(tools.act({"do": "window", "op": "minimize"}), "window: minimize")
    contains(tools("windows")["text"], "minimized")
    contains(tools.act({"do": "window", "op": "restore"}, {"do": "window", "op": "resize", "size": [720, 592]}), "(720×592)")


def check_pictures(tools, start):
    whole = tools("look", window=APP, marks=True)
    assert base64.b64decode(whole["jpeg"])[:2] == b"\xff\xd8"
    part = tools("look", window=APP, region=[0, 0, 100, 100])
    assert len(part["jpeg"]) < len(whole["jpeg"])
    assert tools("look", window="screen")["jpeg"]
    contains(tools("look", window=APP, region=[5000, 0, 10, 10])["text"], "outside the picture")


def check_scripts(tools, start):
    contains(tools("script", code='tell application "System Events" to return name of startup disk')["text"], "Macintosh HD")
    contains(tools("script", code="[1, 2].map(n => n * 2).join('-')", language="javascript")["text"], "2-4")
    assert tools("script", code="error \"no such thing\"")["refused"]
    contains(tools("script", code="delay 20", seconds=1)["text"], "was stopped")


def check_reading_only(tools, start):
    only = Tools("read")
    assert only("act", window=APP, steps=[button("Count")])["refused"]
    assert only("open", app=APP)["refused"]
    assert only("script", code='tell application "Finder" to empty trash')["refused"]
    contains(only("view", window=APP)["text"], "Counted")
    only.close()
    assert told()[start:] == []


def check_questions(tools, start):
    """What cannot be taken back is asked about, and only that. Another program gives the person's answer."""
    asking = Tools("ask")
    asking.act(button("Count"))
    for answer, wanted in [("Don’t Allow", "The person said no"), ("Allow", "clicked “Send”")]:
        said = []
        asked = threading.Thread(target=lambda: said.append(asking.act(button("Send"))))
        asked.start()
        contains(answer_question(asking.process.pid, answer), "Click “Send” in")
        asked.join(20)
        contains(said[0], wanted)
    asking.close()
    assert told()[start:].count("pressed Send") == 1


def answer_question(program, answer):
    code = f'''tell application "System Events" to tell (first process whose unix id is {program})
        set said to value of static texts of window 1
        click button "{answer}" of window 1
        return said
    end tell'''
    end = time.time() + 10
    while time.time() < end:
        said = run_script(code, "AppleScript")
        if said:
            return said
        time.sleep(0.2)
    raise AssertionError("nobody was asked")


def check_stopping(tools, start):
    """Stop in the menu bar ends what is being done, and what comes after, until the person lets it go on."""
    said = []
    long = threading.Thread(target=lambda: said.append(tools.act({"do": "wait", "seconds": 20}, button("Count"))))
    long.start()
    time.sleep(1)
    press = f'''tell application "System Events" to tell menu bar item 1 of menu bar 1 of (first process whose unix id is {tools.process.pid})
        click
        click menu item 2 of menu 1
    end tell'''
    run_script(press, "AppleScript")
    long.join(5)
    assert said, "it went on"
    contains(said[0], "The person stopped this")
    assert tools("view", window=APP)["refused"]
    run_script(press, "AppleScript")
    time.sleep(0.5)
    assert not tools("view", window=APP)["refused"]
    assert "counted" not in " ".join(told()[start:])


def check_agents(tools, start):
    client = Client()
    found = client.ask(1, "server/discover", {"_meta": MODERN})["result"]
    assert found["supportedVersions"] == ["2026-07-28"] and found["resultType"] == "complete"
    names = [tool["name"] for tool in client.ask(2, "tools/list", {"_meta": MODERN})["result"]["tools"]]
    assert names == ["windows", "open", "view", "act", "look", "script"], names
    looked = client.ask(3, "tools/call", {"_meta": MODERN, "name": "look", "arguments": {"window": APP}})["result"]
    assert [part["type"] for part in looked["content"]] == ["text", "image"] and not looked["isError"]
    assert client.ask(4, "tools/call", {"_meta": MODERN, "name": "dance"})["error"]["code"] == -32602
    # What is called off gets no answer, and the next request does.
    client.send(id=5, method="tools/call", params={"_meta": MODERN, "name": "act", "arguments": {"window": APP, "steps": [{"do": "wait", "seconds": 30}, button("Count")]}})
    time.sleep(0.5)
    client.send(method="notifications/cancelled", params={"requestId": 5})
    begun = time.time()
    assert client.ask(6, "tools/call", {"_meta": MODERN, "name": "windows"})["id"] == 6
    assert time.time() - begun < 5
    client.close()
    assert told()[start:] == []

    older = Client("read")
    assert older.ask("a", "initialize", {"protocolVersion": "2025-11-25", "capabilities": {}, "clientInfo": {"name": "old"}})["result"]["protocolVersion"] == "2025-11-25"
    older.send(method="notifications/initialized")
    assert older.ask("b", "ping", {})["result"] == {}
    assert [tool["name"] for tool in older.ask("c", "tools/list", {})["result"]["tools"]] == ["windows", "view", "look", "script"]
    contains(older.ask("d", "tools/call", {"name": "view", "arguments": {"window": APP}})["result"]["content"][0]["text"], "Fixture")
    older.close()


def main():
    names = sys.argv[2:]
    checks = [(name[6:], check) for name, check in globals().items() if name.startswith("check_") and (not names or name[6:] in names)]
    failed = 0
    # What the person is writing. Without an app in front macOS would give the front to any that opens.
    LETTER.write_text("")
    subprocess.run(["open", "-a", "TextEdit", LETTER], check=True)
    while not person().endswith("TextEdit"):
        time.sleep(0.2)
    for name, check in checks:
        quit_app()
        LOG.unlink(missing_ok=True)
        tools = Tools()
        begun = time.time()
        try:
            before = person()
            opened = tools("open", app=APP)
            assert not opened["refused"], opened["text"]
            check(tools, len(told()))
            assert person() == before, f"the person was at {before} and is now at {person()}"
            print(f"ok      {name} ({time.time() - begun:.1f} s)")
        except Exception as problem:
            failed += 1
            print(f"FAILED  {name}: {type(problem).__name__}: {problem}")
        finally:
            tools.process.kill()
    quit_app()
    print(f"{len(checks) - failed} of {len(checks)} passed")
    sys.exit(failed > 0)


if __name__ == "__main__":
    main()
