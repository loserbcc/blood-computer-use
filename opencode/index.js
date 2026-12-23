// Gives opencode the tools of the computer-use program that is in the folder above this one, as mac_view, mac_act and so on.

import { realpathSync } from "node:fs"
import path from "node:path"

const SERVER = "mac"
const program = path.join(realpathSync(import.meta.dirname), "..", "computer-use")

export default {
  id: "computer-use",
  async setup(ctx) {
    await ctx.mcp.transform((editor) => {
      // What someone wrote into their own config stays as it is.
      if (editor.get(SERVER)) return
      editor.set(SERVER, {
        type: "local",
        command: [program, "mcp", "--mode", ctx.options.mode ?? "ask"],
        // Using an app is one look and one step at a time, so there is nothing to gain from calling the tools in code.
        codemode: false,
      })
    })
  },
}
