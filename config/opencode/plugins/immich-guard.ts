// Immich privacy guard (2026-12-01): every shell command and file path goes
// through `immich-guard` (the immich module in the private server repo, the
// rule set shared with omp and Claude Code) before OpenCode runs it; a blocked
// call throws, which refuses it. Hosts without Immich have no immich-guard
// binary and allow everything. Catches drift, not an adversary.
import { spawnSync } from "node:child_process"
import { homedir } from "node:os"
import { join } from "node:path"

const GUARD = join(homedir(), ".nix-profile", "bin", "immich-guard")
const SHELL_TOOLS = new Set(["bash", "shell"])
const PATH_TOOLS = new Set(["read", "grep", "glob", "list"])

// [mode, text]: shell commands are checked by what they run, paths by where
// they point.
function texts(tool: string, args: Record<string, unknown>): [string, string][] {
  if (SHELL_TOOLS.has(tool)) return typeof args.command === "string" ? [["check", args.command]] : []
  if (PATH_TOOLS.has(tool)) {
    return ["filePath", "path", "file_path"]
      .map((k) => args[k])
      .filter((v): v is string => typeof v === "string")
      .map((v): [string, string] => ["path", v])
  }
  return []
}

const ImmichGuard = async () => ({
  "tool.execute.before": async (input: { tool: string }, output: { args?: Record<string, unknown> }) => {
    const tool = String(input?.tool ?? "").toLowerCase()
    for (const [mode, text] of texts(tool, output?.args ?? {})) {
      const r = spawnSync(GUARD, [mode], { input: text, encoding: "utf8", timeout: 10_000 })
      if (r.error) return // no guard on this host
      if (r.status === 2) throw new Error((r.stderr || "Blocked by immich-guard.").trim())
    }
  },
})

export default { id: "immich-guard", server: ImmichGuard }
