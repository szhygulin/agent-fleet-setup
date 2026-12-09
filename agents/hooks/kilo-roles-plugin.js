// kilo-roles-plugin.js — the Kilo CLI plugin of the role files. install.sh links
// it as ~/.config/kilo/plugin/role-files.js. For each model request of a
// session, it runs kilo-roles.sh, which sits beside the real file of this
// plugin, and adds its output (the role files and the handoff file of a seat)
// to the system prompt. A session with no seat role gets nothing.
// The line that tells the seat to re-arm its wake paths comes only in the first
// request of the session in this process (a start or a resume) and in the first
// request after a compaction. Each other request gets ROLE_FILES_REARM=0, so the
// seat does not arm a second cron or watcher at each turn.
// Docs: https://kilo.ai/docs/automate/extending/plugins
// ASSUMED: experimental.chat.system.transform gets (input: {sessionID}, output: {system: string[]}).
// ASSUMED: the event hook gets {event: {type: "session.compacted", properties: {sessionID}}}
// after a compaction, as in OpenCode.
import { spawnSync } from "node:child_process"
import { realpathSync } from "node:fs"
import { dirname, join } from "node:path"
import { fileURLToPath } from "node:url"

const adapter = join(dirname(realpathSync(fileURLToPath(import.meta.url))), "kilo-roles.sh")

const RoleFiles = async ({ directory }) => {
  const armed = new Set() // the sessions that got the re-arm line since their start or last compaction
  return {
    event: async ({ event } = {}) => {
      if (event?.type === "session.compacted") armed.delete(event.properties?.sessionID)
    },
    "experimental.chat.system.transform": async (input, output) => {
      if (!input?.sessionID || !Array.isArray(output?.system)) return
      const first = !armed.has(input.sessionID)
      const r = spawnSync("bash", [adapter], {
        input: JSON.stringify({ sessionID: input.sessionID, directory: directory ?? "" }),
        encoding: "utf8", timeout: 10000,
        env: { ...process.env, ROLE_FILES_REARM: first ? "1" : "0" },
      })
      const text = r.status === 0 ? (r.stdout || "").trim() : "" // fail open
      if (!text) return
      output.system.push(text)
      armed.add(input.sessionID)
    },
  }
}

export default { id: "role-files", server: RoleFiles }
