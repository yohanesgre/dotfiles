import { describe, expect, test } from 'bun:test';
import { chmod, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const repository = fileURLToPath(new URL('../../../../', import.meta.url));
const moduleURL = new URL('./command-center.ts', import.meta.url).href;
const resolver = fileURLToPath(new URL('../../work-plans/scripts/plan-root.sh', import.meta.url));

async function scenario(body: string, goal: { state?: string; bin?: 'missing' | 'fail' } = {}): Promise<Record<string, unknown>> {
  const directory = await mkdtemp(join(tmpdir(), 'h2h-controller-test-'));
  const stub = join(directory, 'goal-stub.sh');
  await writeFile(stub, `#!/bin/bash
echo "$@ | $GOAL_PLAN_ROOT" >> "${directory}/goal-calls.log"
[ "$1" = status ] || exit 9
[ "$2" = fixture-goal ] || { echo "no such goal: $2" >&2; exit 1; }
echo '{"slug":"fixture-goal","state":"${goal.state ?? 'APPROVED'}"}'
`);
  await chmod(stub, 0o755);
  const goalBin = goal.bin === 'missing' ? join(directory, 'no-such-goal') : goal.bin === 'fail' ? '/bin/false' : stub;
  const setup = `
    import { mkdirSync, writeFileSync, existsSync, readFileSync } from 'node:fs';
    import { join, dirname, basename } from 'node:path';
    import { execFileSync } from 'node:child_process';
    import { handleControl } from ${JSON.stringify(moduleURL)};
    const cwd = ${JSON.stringify(repository)};
    const root = execFileSync('bash', [${JSON.stringify(resolver)}], {cwd, encoding:'utf8'}).trim();
    const owner = {harness:'omp',session_id:'controller-test-owner',cwd};
    const other = {...owner,session_id:'controller-test-other'};
    const request = {goal_id:'fixture-goal'};
    const spec = {goal:'Read-only fixture',acceptance:['Required outcome evidenced'],approval_revision:'gate-1',max_running_coordinators:1,plans:[{
      plan_id:'alpha',approved_revision:'plan-1',scope:{in:['Read fixture'],out:['Repository mutation']},acceptance:['Read fixture'],
      runtime:{harness:'omp',runtime_version:'18.12.6',model:null},lifecycle_permissions:['launch','stop'],worktree:cwd,
    }]};
    const calls = () => existsSync(process.env.CALLS_LOG) ? readFileSync(process.env.CALLS_LOG,'utf8').trim().split('\\n') : [];
    function prepare(state='PLAN') {
      const dir=join(root,'alpha'); mkdirSync(dir,{recursive:true});
      writeFileSync(join(dir,'plan.md'),'# Fixture\\ngoal: fixture-goal\\n## Scope\\nIn: read fixture\\nOut: repository mutation\\n');
      writeFileSync(join(dir,'status.md'),'state: '+state+'\\nts: 1000\\nmsg: fixture\\n');
      writeFileSync(join(dir,'report.md'),'# Report: alpha\\nresult: done\\ntests: fixture evidence\\n');
      return dir;
    }
  `;
  try {
    const child = Bun.spawn(['bun', '--eval', setup + body], {
      cwd: repository,
      env: { ...process.env, XDG_STATE_HOME: join(directory, 'state'), WORK_PLANS_H2H_ROLE: 'center', GOAL_BIN: goalBin, CALLS_LOG: join(directory, 'goal-calls.log') },
      stdout: 'pipe', stderr: 'pipe',
    });
    const [stdout, stderr, code] = await Promise.all([new Response(child.stdout).text(), new Response(child.stderr).text(), child.exited]);
    if (code !== 0) throw new Error(`Controller scenario failed (${code}): ${stderr}`);
    return JSON.parse(stdout.trim()) as Record<string, unknown>;
  } finally {
    await rm(directory, { recursive: true, force: true });
  }
}

describe('command-center ownership and acceptance', () => {
  test('unknown status does not create tracking or manager state', async () => {
    const result = await scenario(`
      const result = await handleControl({...request,action:'status'},owner);
      console.log(JSON.stringify({exists:result.exists,tracking_created:existsSync(root),manager_created:existsSync(join(dirname(root),'.centers',basename(root)))}));
    `);
    expect(result).toEqual({ exists: false, tracking_created: false, manager_created: false });
  });

  test('foreign manager can observe but cannot revise an owned goal', async () => {
    const result = await scenario(`
      prepare();
      await handleControl({...request,action:'create_goal',payload:{spec}},owner);
      const before = await handleControl({...request,action:'status'},owner);
      const view = await handleControl({...request,action:'status'},other);
      let rejected=false;
      try { await handleControl({...request,action:'revise_goal',payload:{spec:{...spec,approval_revision:'gate-2'}}},other); } catch { rejected=true; }
      const after = await handleControl({...request,action:'status'},owner);
      console.log(JSON.stringify({rejected,read_only:view.read_only,before_revision:before.record.approval_revision,after_revision:after.record.approval_revision,owner:after.record.manager.session_id}));
    `);
    expect(result).toEqual({ rejected: true, read_only: true, before_revision: 'gate-1', after_revision: 'gate-1', owner: 'controller-test-owner' });
  });

  test('coordinator role cannot create a recursive center', async () => {
    const result = await scenario(`
      prepare();
      process.env.WORK_PLANS_H2H_ROLE='coordinator';
      let rejected=false;
      try { await handleControl({...request,action:'create_goal',payload:{spec}},owner); } catch { rejected=true; }
      console.log(JSON.stringify({rejected,manager_created:existsSync(join(dirname(root),'.centers',basename(root)))}));
    `);
    expect(result).toEqual({ rejected: true, manager_created: false });
  });

  test('relative and nested coordinator paths fail before launch ownership is reserved', async () => {
    for (const worktree of ['.', join(repository, 'config')]) {
      const result = await scenario(`
        prepare();
        spec.plans[0].worktree=${JSON.stringify(worktree)};
        await handleControl({...request,action:'create_goal',payload:{spec}},owner);
        const before=await handleControl({...request,action:'status'},owner);
        let rejected=false;
        try { await handleControl({...request,action:'start',plan_id:'alpha',request_id:'unsafe-path'},owner); } catch { rejected=true; }
        const after=await handleControl({...request,action:'status'},owner);
        console.log(JSON.stringify({rejected,coordinator:after.record.plans[0].coordinator,journal_unchanged:before.record.applied_seq===after.record.applied_seq}));
      `);
      expect(result).toEqual({ rejected: true, coordinator: null, journal_unchanged: true });
    }
  });

  test('verified adopted child outcome closes the center without touching goal state', async () => {
    const result = await scenario(`
      const dir=prepare('DONE');
      const originalReport=readFileSync(join(dir,'report.md'),'utf8');
      spec.plans[0].adoption={state:'DONE',evidence:['fixture-read'],report_path:join(dir,'report.md')};
      await handleControl({...request,action:'create_goal',payload:{spec}},owner);
      const before=await handleControl({...request,action:'status'},owner);
      const callsBefore=calls().length;
      const done=await handleControl({...request,action:'close_center',payload:{approval_revision:'gate-1',evidence:['Required outcome evidenced']}},owner);
      const after=await handleControl({...request,action:'status'},owner);
      let oldAction='accepted';
      try { await handleControl({...request,action:'complete_goal',payload:{}},owner); } catch { oldAction='rejected'; }
      const newCalls=calls().slice(callsBefore);
      console.log(JSON.stringify({before:before.record.completion,closed:after.record.completion.approval_revision,center_closed:done.center_closed,goal_state:done.goal_status.state,aggregate_exists:existsSync(done.report_path),child_report_preserved:readFileSync(join(dir,'report.md'),'utf8')===originalReport,oldAction,only_status_reads:newCalls.every(line=>line.startsWith('status fixture-goal --json'))&&newCalls.length>=1,goal_md_written:existsSync(join(root,'goals'))}));
    `);
    expect(result).toEqual({ before: null, closed: 'gate-1', center_closed: true, goal_state: 'APPROVED', aggregate_exists: true, child_report_preserved: true, oldAction: 'rejected', only_status_reads: true, goal_md_written: false });
  });

  test('create_goal checks the goal CLI with GOAL_PLAN_ROOT and persists under .centers', async () => {
    for (const state of ['APPROVED', 'IN_PROGRESS']) {
      const result = await scenario(`
        prepare();
        await handleControl({...request,action:'create_goal',payload:{spec}},owner);
        console.log(JSON.stringify({calls:calls().map(line=>line.split(' | ')[0]),root_arg:calls()[0].split(' | ')[1]===root,centers:existsSync(join(dirname(root),'.centers',basename(root),'fixture-goal','goal.json')),old_root:existsSync(join(dirname(root),'.goals'))}));
      `, { state });
      expect(result).toEqual({ calls: ['status fixture-goal --json'], root_arg: true, centers: true, old_root: false });
    }
  });

  test('create_goal refuses a wrong goal state, an unknown goal and a missing CLI without persisting', async () => {
    const attempt = `
      prepare();
      let error='';
      try { await handleControl({...request,action:'create_goal',payload:{spec}},owner); } catch (e) { error=String(e.message); }
      console.log(JSON.stringify({error,persisted:existsSync(join(dirname(root),'.centers',basename(root)))}));
    `;
    const wrong = await scenario(attempt, { state: 'DRAFT' });
    expect(wrong.persisted).toBe(false);
    expect(String(wrong.error)).toContain('DRAFT');
    const unknown = await scenario(attempt.replace('request,action', 'request,goal_id:"other-goal",action'), {});
    expect(unknown.persisted).toBe(false);
    expect(String(unknown.error)).toContain('no such goal');
    const missing = await scenario(attempt, { bin: 'missing' });
    expect(missing.persisted).toBe(false);
    expect(String(missing.error)).toContain('goal CLI');
    const failing = await scenario(attempt, { bin: 'fail' });
    expect(failing.persisted).toBe(false);
    expect(String(failing.error)).toContain('failed');
  });

  test('plans without goal: <goal_id> in plan.md are refused by create_goal and start', async () => {
    const result = await scenario(`
      const dir=prepare();
      writeFileSync(join(dir,'plan.md'),'# Fixture\\ngoal: another-goal\\n');
      let wrong='';
      try { await handleControl({...request,action:'create_goal',payload:{spec}},owner); } catch (e) { wrong=String(e.message); }
      writeFileSync(join(dir,'plan.md'),'# Fixture\\n');
      let none='';
      try { await handleControl({...request,action:'create_goal',payload:{spec}},owner); } catch (e) { none=String(e.message); }
      writeFileSync(join(dir,'plan.md'),'# Fixture\\ngoal: fixture-goal # slug\\n');
      await handleControl({...request,action:'create_goal',payload:{spec}},owner);
      writeFileSync(join(dir,'plan.md'),'# Fixture\\n');
      let start='';
      try { await handleControl({...request,action:'start',plan_id:'alpha',request_id:'no-goal-line'},owner); } catch (e) { start=String(e.message); }
      console.log(JSON.stringify({wrong,none,start}));
    `);
    expect(String(result.wrong)).toContain('another-goal');
    expect(String(result.none)).toContain('no goal: line');
    expect(String(result.start)).toContain('must carry `goal: fixture-goal`');
  });
});
