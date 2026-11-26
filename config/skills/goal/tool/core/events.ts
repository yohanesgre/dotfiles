import { existsSync, readFileSync } from "node:fs"
import { join } from "node:path"
import { writeSafe } from "./paths"

export interface LogEntry {
  readonly event: string
  readonly actor: string
  readonly from: string
  readonly to: string
  readonly revision: number
}

export const eventsFile = (dir: string): string => join(dir, "events.log")

/** Append-only: `<iso> | <event> | <actor> | <from> -> <to> | r<rev>`. */
export function logEvent(dir: string, e: LogEntry, now: Date = new Date()): string {
  const line = `${now.toISOString()} | ${e.event} | ${e.actor} | ${e.from} -> ${e.to} | r${e.revision}\n`
  writeSafe(eventsFile(dir), line, { append: true })
  return line
}

export function readEvents(dir: string): string[] {
  const f = eventsFile(dir)
  return existsSync(f) ? readFileSync(f, "utf8").split("\n").filter(Boolean) : []
}
