import type { ExtensionAPI } from '@earendil-works/pi-coding-agent';
import { homedir } from 'node:os';
import { resolve, sep } from 'node:path';

// ringle vault write guard (2026-12-17; ringle DESIGN.md §18). Remotely Save
// syncs the ringle vault to R2 and treats any local file change as the
// human's own edit, so an agent writing there could forge an approval
// (`review: approve` in inbox/ai/*.md) or edit final notes. Agents must use
// the ringle MCP tools instead. Reads stay allowed.
//
// DEFENCE IN DEPTH, NOT A GUARANTEE: `bash` and MCP servers can still write
// there; only the structured edit/write tools are path-checked.
const VAULT = resolve(homedir(), 'Obsidian', 'ringle');
const VAULT_REL = ['Obsidian', 'ringle'].join('/');
const WRITE_TOOLS: Record<string, true> = { edit: true, write: true };

function inVault(p: string): boolean {
  const abs = resolve(p.startsWith('~/') ? homedir() + p.slice(1) : p);
  return abs === VAULT || abs.startsWith(VAULT + sep);
}

function targets(input: Record<string, unknown>): string[] {
  const out: string[] = [];
  for (const k of ['path', '_path', 'file_path']) {
    if (typeof input[k] === 'string') out.push(input[k] as string);
  }
  if (Array.isArray(input.paths)) {
    for (const v of input.paths) if (typeof v === 'string') out.push(v);
  }
  return out;
}

export default function ringleVaultGuard(pi: ExtensionAPI): void {
  pi.on('tool_call', event => {
    if (!WRITE_TOOLS[event.toolName]) return undefined;
    // Fail closed: if the vault path is mentioned anywhere in the raw input,
    // block even when no target field was recognised.
    const mentioned = JSON.stringify(event.input).includes(VAULT_REL);
    if (targets(event.input).some(inVault) || mentioned) {
      return {
        block: true,
        reason:
          'Writes under the ringle vault are blocked: Remotely Save would sync them as the human\'s own edits. Use the ringle MCP tools instead (ringle DESIGN.md §18).',
      };
    }
    return undefined;
  });
}
