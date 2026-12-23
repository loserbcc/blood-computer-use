# Security

A program that can use your apps can do what you can do in them. These are the limits of what protects you here.

- **Modes are a help to a careful agent.** `ask` goes by the names of buttons and by the kind of step. An app that calls its
  Delete button something else gets past it. Of scripts, only AppleScript that plainly just reads runs without a question.
- **What is in a window can lie.** A web page or a mail can hold words meant to steer an agent. They reach it inside
  `<app-content trust="untrusted">`, and the guide says that they are never orders, but no model is proof against this.
- **An agent can press buttons in other windows, and so also the ones that ask you to allow something** in the agent's own
  app. Give `full` only where that does not matter, such as in a virtual machine.
- **macOS gives its permission to the app that starts the program.** Everything else you start from that app has it too.
- **Your keys pass through it while an app is used.** An app behind the others takes the keyboard when it has a menu open,
  and then what you type is handed on to the app you are in. It is not looked at, kept or told to the agent.
- **Nothing leaves your Mac.** There is no network code, and nothing is written to disk but the picture you ask for with
  `--picture`. What the tools answer goes to your agent, and from there to the model you use.

To tell of a hole, use *Report a vulnerability* under this repository's Security tab.
