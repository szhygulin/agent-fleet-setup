// kilo-plugin.js — the Kilo CLI plugin of the seat guard. install.sh links it
// as ~/.config/kilo/plugin/seat-guard.js. It sends each task and bash call to
// kilo.sh, which sits beside the real file of this plugin.
// Docs: https://kilo.ai/docs/automate/extending/plugins
import { spawnSync } from "node:child_process"
import { realpathSync } from "node:fs"
import { dirname, join } from "node:path"
import { fileURLToPath } from "node:url"

const adapter = join(dirname(realpathSync(fileURLToPath(import.meta.url))), "kilo.sh")

const SeatGuard = async ({ client }) => ({
  "tool.execute.before": async (input, output) => {
    if (input.tool !== "task" && input.tool !== "bash") return
    let parentID = null
    try { parentID = (await client.session.get({ path: { id: input.sessionID } }))?.data?.parentID ?? null } catch {}
    const r = spawnSync("bash", [adapter], {
      input: JSON.stringify({ tool: input.tool, sessionID: input.sessionID, parentID, args: output.args }),
      encoding: "utf8", timeout: 10000,
    })
    let out = null
    try { out = JSON.parse(r.stdout || "null")?.hookSpecificOutput } catch { return } // fail open
    if (out?.permissionDecision === "deny") throw new Error(out.permissionDecisionReason)
    if (out?.updatedInput) Object.assign(output.args, out.updatedInput)
  },
})

export default { id: "seat-guard", server: SeatGuard }
