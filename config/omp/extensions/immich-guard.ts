import type { ExtensionAPI } from '@oh-my-pi/pi-coding-agent';
import { spawnSync } from 'node:child_process';
import { homedir } from 'node:os';
import { join } from 'node:path';

// Immich privacy guard (2026-12-01). A cloud model with a shell bypassed the
// immich-private boundary: it read ~/.config/immich/api.key, curled the API
// (uploads, metadata edits) and ran psql in immich_postgres, even after being
// told to use ask_photos. Server-repo rules and the immich-ops skill did not
// stop it, so every shell command and file path goes through `immich-guard`
// (the immich module in the private server repo, one rule set shared with
// opencode and Claude Code) before omp runs it.
//
// Hosts without Immich have no immich-guard binary: the call is allowed.
// Catches drift, not an adversary: an obfuscated command is not matched.
const GUARD = join(homedir(), '.nix-profile', 'bin', 'immich-guard');
const SHELL_TOOLS = new Set(['bash', 'eval']);
const PATH_TOOLS = new Set(['read', 'grep', 'find', 'glob']);

// [mode, text]: shell commands are checked by what they run, paths by where
// they point.
function texts(tool: string, input: Record<string, unknown>): [string, string][] {
  if (SHELL_TOOLS.has(tool)) {
    return ['command', 'code', 'input']
      .map(k => input[k])
      .filter((v): v is string => typeof v === 'string')
      .map(v => ['check', v]);
  }
  if (PATH_TOOLS.has(tool)) {
    const out: [string, string][] = [];
    for (const k of ['path', '_path', 'file_path']) if (typeof input[k] === 'string') out.push(['path', input[k] as string]);
    if (Array.isArray(input.paths)) for (const v of input.paths) if (typeof v === 'string') out.push(['path', v]);
    return out;
  }
  return [];
}

export default function immichGuard(pi: ExtensionAPI): void {
  pi.on('tool_call', event => {
    for (const [mode, text] of texts(event.toolName, event.input)) {
      const r = spawnSync(GUARD, [mode], { input: text, encoding: 'utf8', timeout: 10_000 });
      if (r.error) return undefined; // no guard on this host
      if (r.status === 2) {
        return { block: true, reason: (r.stderr || 'Blocked by immich-guard.').trim() };
      }
    }
    return undefined;
  });
}
