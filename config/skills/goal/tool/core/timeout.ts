// A cmd check may end with ` [timeout <n>s|<n>m]`. The suffix is part of the
// check text (so it is covered by acceptance_hash) and stripped before running.

export const DEFAULT_TIMEOUT_MS = 120_000
export const MAX_TIMEOUT_MS = 60 * 60_000

export interface ParsedCheck {
  cmd: string
  timeoutMs: number | null
  error: string | null
}

const STRICT = /\s\[timeout (\d+)(s|m)\]\s*$/
const ANY = /\[timeout\b[^\]]*\]\s*$/

export function parseCmdCheck(check: string): ParsedCheck {
  const m = STRICT.exec(check)
  if (!m) {
    if (ANY.test(check)) return { cmd: check, timeoutMs: null, error: "unparsable timeout; write ` [timeout <n>s]` or ` [timeout <n>m]`" }
    return { cmd: check, timeoutMs: null, error: null }
  }
  const ms = Number(m[1]) * (m[2] === "m" ? 60_000 : 1000)
  const cmd = check.slice(0, m.index).trimEnd()
  if (ms <= 0) return { cmd, timeoutMs: null, error: "timeout must be at least 1s" }
  if (ms > MAX_TIMEOUT_MS) return { cmd, timeoutMs: null, error: "timeout is over the 60m cap" }
  return { cmd, timeoutMs: ms, error: null }
}

export function fmtDuration(ms: number): string {
  if (ms >= 60_000 && ms % 60_000 === 0) return `${ms / 60_000}m`
  if (ms >= 1000 && ms % 1000 === 0) return `${ms / 1000}s`
  return `${ms}ms`
}
