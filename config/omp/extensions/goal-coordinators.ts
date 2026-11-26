import type { ExtensionAPI } from '@oh-my-pi/pi-coding-agent';
import { homedir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import type { handleControl } from '../../skills/orchestration/runtime/command-center';

export default function goalCoordinators(pi: ExtensionAPI): void {
  const z = pi.zod;
  let runtime: Promise<{ handleControl: typeof handleControl }> | undefined;

  // Input hooks precede builtin /goal dispatch; extension commands do not.
  // Keep explicit native controls separate from workflow intake.
  pi.on('input', event => {
    if (process.env.WORK_PLANS_H2H_ROLE === 'coordinator') return;
    const text = event.text.trim();
    if (/^\/goal\s+(?:set|show|pause|resume|drop|budget)(?:\s|$)/i.test(text)) return;
    const match = /^\/goal(?:\s+([\s\S]+))?$/i.exec(text);
    if (!match) return;
    return { text: match[1] ? `/skill:goal ${match[1].trim()}` : '/skill:goal' };
  });

  pi.registerTool({
    name: 'h2h_control',
    label: 'Orchestration command center',
    description: 'Manage the multi-plan orchestration command center (one harness coordinator per plan) through shared H2H. Pass request with action and goal_id (the slug of the goal CLI goal the plans serve; plans carry `goal: <goal_id>` in plan.md); plan mutations also need plan_id and stable request_id. Actions: create_goal (registers the center; requires the goal APPROVED or IN_PROGRESS), revise_goal, close_center (records the center closed once all plans are verified and released; returns goal CLI status for information only), status, start, send, permission, cancel, stop, reconcile, wait, verify (the manager\'s plan-level release attestation, not the goal verdict), reopen_plan. The goal verdict comes only from the goal CLI\'s auto-verify when the last linked plan closes; never set it from here. Start obtains no-work ACK; send starts work. Review pending permission scope through status before allowing. Frozen approval required; cancel is not shutdown.',
    parameters: z.object({ request: z.record(z.string(), z.unknown()) }),
    async execute(_id, { request }, signal, onUpdate, ctx) {
      const session_id = ctx.sessionManager.getSessionId();
      if (!session_id) throw new Error('H2H requires an authoritative current OMP session');
      const api = await (runtime ??= import(pathToFileURL(join(
        process.env.WORK_PLANS_H2H_RUNTIME
          ? resolve(process.env.WORK_PLANS_H2H_RUNTIME)
          : join(homedir(), '.agents/skills/orchestration/runtime'),
        'command-center.ts',
      )).href));
      const result = await api.handleControl(request, { harness: 'omp', session_id, cwd: ctx.cwd }, {
        signal,
        progress(value) {
          onUpdate?.({ content: [{ type: 'text', text: JSON.stringify(value) }], details: value });
        },
      });
      return { content: [{ type: 'text', text: JSON.stringify(result) }], details: result };
    },
  });
}
