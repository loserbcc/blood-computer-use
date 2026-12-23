# blood-computer-use

Lets an AI agent, or any program, use the apps on a Mac while you keep using it yourself. Your pointer, your keyboard and
the window you are in stay yours.

- **In the background.** Clicks and keys go to one window, wherever it is, and not through your pointer.
- **Words before pictures.** A window is read as a short list of what is in it, with a ref for each thing. After every
  step the agent is told what changed. Screenshots are there for what words do not show.
- **You stay in charge.** The menu bar shows which app is being used and by whom, with a Stop. By default you are asked
  before something is sent, bought, published or deleted.
- **For any agent or language.** An opencode plugin, an MCP server, a command line program, a C library and a [Blood](https://blood-lang.org)
  package, all with the same six tools.

It needs an Apple silicon Mac with macOS 15 or later. It is written in Blood, with Objective-C where it talks to macOS.

## Start

```sh
curl -L https://github.com/robzilla1738/blood-computer-use/releases/latest/download/computer-use-macos-arm64.tar.gz | tar xz
cd computer-use-macos-arm64
./computer-use allow
```

`allow` opens the pages of System Settings where macOS lets it use other apps (Accessibility) and take pictures of them
(Screen Recording). macOS gives this to the app that starts the program, such as Terminal or your editor, so that is the
one to turn on.

Then add it to your agent.

**opencode** 2. A plugin comes with the download, so one link sets it all up:

```sh
mkdir -p ~/.config/opencode/plugins
ln -s "$PWD/opencode" ~/.config/opencode/plugins/computer-use
```

The agent now has `mac_view`, `mac_act` and the others as tools of its own, and is told how to use them. Pictures from
`mac_look` go to the model. opencode does not ask before it uses them, in the plan agent either, and leaves that to the
program. Your own rules hold for them as for any tool. These have the plan agent ask, and turn scripts off:

```json
{
  "permissions": [{ "action": "mac_script", "resource": "*", "effect": "deny" }],
  "agents": { "plan": { "permissions": [{ "action": "mac_act", "resource": "*", "effect": "ask" }] } }
}
```

To use another [mode](#what-it-may-do), name the plugin in `opencode.json` in place of the link:

```json
{ "plugins": [{ "package": "/path/to/computer-use-macos-arm64/opencode", "options": { "mode": "full" } }] }
```

**Claude Code** and **Codex**:

```sh
claude mcp add mac -- "$PWD/computer-use" mcp
codex mcp add mac -- "$PWD/computer-use" mcp
```

Most others take this:

```json
{ "mcpServers": { "mac": { "command": "/path/to/computer-use", "args": ["mcp"] } } }
```

## What an agent sees

```
> open {"app": "Calculator"}
Window w893 of Calculator: Calculator (230×408)

- window "Calculator" [ref=e1]
  - scrollarea "Edit field" [ref=e6] [focused]
    - text [ref=e7]: "0"
  - button "7" [ref=e12]
  - button "Multiply" [ref=e15]
  …

> act {"steps": [{"do": "click", "name": "7"}, {"do": "click", "ref": "e15"}, {"do": "type", "text": "6="}]}
1. clicked “7”
2. clicked “Multiply”
3. typed 2 characters where the keyboard is

What changed:
  - window "Calculator" [ref=e1]
+   - scrollarea "Last Expression" [ref=e31]
+     - text [ref=e32]: "7×6"
    - scrollarea "Edit field" [ref=e6]
+     - text [ref=e7]: "42"
```

| Tool | What it does |
| --- | --- |
| `windows` | Lists the open windows, and with `find` the apps on the Mac |
| `open` | Opens an app, with files or addresses if there are any |
| `view` | Shows what is in a window, or `find`s, or `read`s only its words, or lists a `menu` |
| `act` | Does steps one after another: click, type, choose, menu, press, scroll, drag, wait, window and more |
| `look` | Takes a picture, with `marks` that put each ref on it |
| `script` | Runs AppleScript or JavaScript for Automation |

`computer-use tools` prints all of it as JSON: each tool with its schema, and a guide for a system prompt.

## What it may do

`--mode` goes after `mcp`, `run` or `call`.

| Mode | |
| --- | --- |
| `read` | Looks, and never acts |
| `ask` | Acts, and asks you first about what cannot be taken back. This is the default |
| `full` | Never asks |

What needs a question is told by the names of buttons and by what a step does. That helps a careful agent. It is no wall
against a bad one: see [SECURITY.md](SECURITY.md).

## From a shell

```sh
computer-use call windows
computer-use call view '{"window": "Notes", "find": ["groceries"]}'
computer-use call look '{"window": "Safari"}' --picture safari.jpg
```

Refs hold for as long as the program runs, so with `call` go by `role` and `name`. For more than one step use `run`, which
takes a line of JSON for each call and answers with another:

```
{"tool": "view", "given": {"window": "Notes"}}
{"text": "Window w12 of Notes: …", "refused": false}
```

A picture comes as `"jpeg"`, in base64.

## From Swift, Python, C and others

`libcomputer_use.dylib` and `computer_use.h` are in the same download. There is an example for each:
[Swift](examples/swift/Sums.swift), [Python](examples/python/sums.py) with a
[module to copy](examples/python/computer_use.py), and [C](examples/c/sums.c).

```python
import computer_use

with computer_use.Session("My agent") as mac:
    mac.call("open", app="Calculator")
    print(mac.call("act", steps=[{"do": "type", "text": "7*6="}]).text)
```

- Call it from the main thread. An app whose AppKit event loop runs there can call it from any other thread.
- A session is for one thread at a time, and answers `COMPUTER_USE_BUSY` to a second one.
- `computer_use_stop` works from any thread, and does what the Stop in the menu bar does.

## From Blood

```sh
blood pkg add github:robzilla1738/blood-computer-use@v0.1.0 --name computer --allow-ffi
```

The program itself also needs `ffi: Ffi {}` in its manifest. [examples/blood](examples/blood) is a whole one. `Mac`
and `Person` are services, so a test can hand in a Mac that is only pretended, and an app can ask its questions in a window
of its own.

## Good to know

- Apps that say little about themselves to accessibility, such as games and some drawing apps, are used through `look` and
  places in the picture.
- Reaching a window behind others takes a few functions of macOS that Apple does not document. Each is looked up when it is
  first needed. Where one is missing the public way is used, and then some apps only listen when they are in front. A step
  with `"front": true` does that, with your own pointer and keys.
- Passwords are never read out, and typing one always asks in `ask` mode.
- `script` can do whatever the app that started the program may do.

## Working on it

```sh
blood check && blood test
sh build.sh
```

It needs [Blood](https://blood-lang.org) 0.0.19 and Xcode's command line tools. `e2e/check.py` uses a small app that writes
down everything it receives, and compares that with what the tools said they did. After each check it makes sure that the
pointer and the front app are still where they were. `e2e/opencode.py` has the real opencode do the same. Run them where nobody is working, such as a virtual machine.

MIT licensed.
