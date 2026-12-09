// kilo-roles-plugin.js — the Kilo CLI plugin of the role files. install.sh links
// it as ~/.config/kilo/plugin/role-files.js. For each model request of a
// session, it runs kilo-roles.sh, which sits beside the real file of this
// plugin, and adds its output (the role files and the handoff file of a seat)
// to the system prompt. A session with no role gets nothing.
// Docs: https://kilo.ai/docs/automate/extending/plugins
// ASSUMED: experimental.chat.system.transform gets (input: {sessionID}, output: {system: string[]}).
import { spawnSync } from "node:child_process"
import { realpathSync } from "node:fs"
import { dirname, join } from "node:path"
import { fileURLToPath } from "node:url"

const adapter = join(dirname(realpathSync(fileURLToPath(import.meta.url))), "kilo-roles.sh")

const RoleFiles = async ({ directory }) => ({
  "experimental.chat.system.transform": async (input, output) => {
    if (!input?.sessionID || !Array.isArray(output?.system)) return
    const r = spawnSync("bash", [adapter], {
      input: JSON.stringify({ sessionID: input.sessionID, directory: directory ?? "" }),
      encoding: "utf8", timeout: 10000,
    })
    const text = r.status === 0 ? (r.stdout || "").trim() : "" // fail open
    if (text) output.system.push(text)
  },
})

export default { id: "role-files", server: RoleFiles }
