import { spawnSync } from "node:child_process"

function git(repo: string, args: string[]): { ok: boolean; out: string } {
  const r = spawnSync("git", ["-C", repo, ...args], { encoding: "utf8" })
  return { ok: r.status === 0, out: (r.stdout ?? "").trim() }
}

/** `origin/HEAD` minus `origin/`, falling back to `main`. */
export function defaultBranch(repo: string): string {
  const r = git(repo, ["symbolic-ref", "--short", "refs/remotes/origin/HEAD"])
  return r.ok && r.out ? r.out.replace(/^origin\//, "") : "main"
}

export function headSha(repo: string): string | null {
  const r = git(repo, ["rev-parse", "HEAD"])
  return r.ok && r.out ? r.out : null
}

export function currentBranch(repo: string): string | null {
  const r = git(repo, ["symbolic-ref", "--short", "-q", "HEAD"])
  return r.ok && r.out ? r.out : null
}

export function isClean(repo: string): boolean {
  const r = git(repo, ["status", "--porcelain"])
  return r.ok && r.out === ""
}

/** Is `sha` an ancestor of (or equal to) the default branch? Tries the local branch, then origin/<branch>. */
export function isMerged(repo: string, sha: string, branch: string): boolean {
  if (!/^[0-9a-f]{7,40}$/i.test(sha)) return false
  for (const ref of [branch, `origin/${branch}`]) {
    if (!git(repo, ["rev-parse", "--verify", "-q", `${ref}^{commit}`]).ok) continue
    return spawnSync("git", ["-C", repo, "merge-base", "--is-ancestor", sha, ref]).status === 0
  }
  return false
}

export interface RepoGuard {
  ok: boolean
  branch: string
  head: string | null
}

/** Cmd checks inside the repo run only on a clean checkout of the default branch. */
export function repoGuard(repo: string): RepoGuard {
  const branch = defaultBranch(repo)
  const head = headSha(repo)
  const ok = head !== null && currentBranch(repo) === branch && isClean(repo)
  return { ok, branch, head }
}
