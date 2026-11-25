import type { ExtensionAPI } from '@oh-my-pi/pi-coding-agent';
import { homedir } from 'node:os';
import { resolve, sep } from 'node:path';

// ringle vault write guard (2026-11-25; ringle DESIGN.md §18).
//
// Remotely Save syncs ~/Obsidian/ringle to R2 and treats any local file change
// as the human's own edit, so an agent writing there could forge an approval
// (`review: approve` in inbox/ai/*.md) or edit final notes. Agents must use the
// ringle MCP tools instead. Reads stay allowed.
//
// omp has no declarative path-scoped write deny: `tools.approval.<tool>` is
// per tool, and `tools.restrictedFolders` PROMPTS on reads too. So this is a
// `tool_call` hook that blocks the file-mutating built-ins when a target path
// is inside the vault (ToolCallEventResult.block, shared-events.ts).
//
// DEFENCE IN DEPTH, NOT A GUARANTEE: `bash`, `eval`, `task` subagent shells and
// MCP servers can still write there; only the structured edit/write tools are
// path-checked.
const VAULT = resolve(homedir(), 'Obsidian', 'ringle');
const WRITE_TOOLS = new Set(['edit', 'write', 'ast_edit']);

function inVault(p: string): boolean {
  const abs = resolve(p.startsWith('~/') ? homedir() + p.slice(1) : p);
  return abs === VAULT || abs.startsWith(VAULT + sep);
}

// Target paths of a call: `path`/`paths` fields (omp normalises hashline edits
// into these) plus any `[PATH#TAG]` header inside a raw hashline patch.
function targets(input: Record<string, unknown>): string[] {
  const out: string[] = [];
  for (const k of ['path', '_path', 'file_path']) {
    if (typeof input[k] === 'string') out.push(input[k] as string);
  }
  if (Array.isArray(input.paths)) {
    for (const v of input.paths) if (typeof v === 'string') out.push(v);
  }
  for (const k of ['input', '_input']) {
    const raw = input[k];
    if (typeof raw === 'string') {
      for (const m of raw.matchAll(/^\S*?\[([^\]#\n]+)#[^\]\n]*\]/gm)) out.push(m[1]);
    }
  }
  return out;
}

export default function ringleVaultGuard(pi: ExtensionAPI): void {
  pi.on('tool_call', event => {
    if (!WRITE_TOOLS.has(event.toolName)) return undefined;
    // Fail closed: if the vault path is mentioned anywhere in the raw input,
    // block even when no target field was recognised.
    const mentioned = JSON.stringify(event.input).includes('Obsidian/ringle');
    if (targets(event.input).some(inVault) || mentioned) {
      return {
        block: true,
        reason:
          'Writes under ~/Obsidian/ringle are blocked: Remotely Save would sync them as the human\'s own edits. Use the ringle MCP tools instead (ringle DESIGN.md §18).',
      };
    }
    return undefined;
  });
}
