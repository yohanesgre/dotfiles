import type { ExtensionAPI } from '@earendil-works/pi-coding-agent';
import { spawnSync } from 'node:child_process';
import { homedir } from 'node:os';
import { join } from 'node:path';

// Immich privacy guard (2026-12-17). Same boundary as the omp extension and
// opencode plugin: every shell command and file path goes through
// `immich-guard` (the immich module in the private server repo, one rule set
// shared with omp, opencode and Claude Code) before pi runs it. Hosts without
// Immich have no immich-guard binary: the call is allowed. Catches drift, not
// an adversary: an obfuscated command is not matched.
const GUARD = join(homedir(), '.nix-profile', 'bin', 'immich-guard');
const SHELL_TOOLS: Record<string, true> = { bash: true, powershell: true };
const PATH_TOOLS: Record<string, true> = {
  read: true,
  grep: true,
  find: true,
  ls: true,
  write: true,
  edit: true,
};

// [mode, text]: shell commands are checked by what they run, paths by where
// they point. Pi's built-in tools take `path`; `file_path` is kept for
// custom tools that follow the other harnesses' spelling.
function texts(tool: string, input: Record<string, unknown>): [string, string][] {
  if (SHELL_TOOLS[tool]) {
    return typeof input.command === 'string' ? [['check', input.command]] : [];
  }
  if (PATH_TOOLS[tool]) {
    return ['path', '_path', 'file_path']
      .map(k => input[k])
      .filter((v): v is string => typeof v === 'string')
      .map((v): [string, string] => ['path', v]);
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
