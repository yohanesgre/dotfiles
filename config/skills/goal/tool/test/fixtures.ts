export const GOOD = (state = "DESIGN", extra = ""): string => `---
goal: demo
title: "Demo goal"
intent: "make the thing"
project: dotfiles
repo: /tmp/repo
state: ${state}
revision: 1
ringle: entry
ringle_enabled: true
device: testhost
created: "2026-01-01T00:00:00.000Z"
state_checked: "2026-01-01T00:00:00.000Z r1"
ringle_stale: false
ringle_entry: null
ringle_snapshot: null
limits:
  maxAttempts: 3
  noProgressLimit: 2
---

# Demo goal

## Intake

\`\`\`text
Input:        repo docs
Output:       a doc with sections X and Y
Constraints:  none
Out of scope: code
Assumptions:  none
Done when:    C1
Fail when:    the source docs are gone
\`\`\`

## Outcomes and acceptance

- A doc exists [user]

| id | criterion | type | required | check | cwd | result | revision | attempts | no_progress | evidence |
|---|---|---|---|---|---|---|---|---|---|---|
| C1 | doc exists | cmd | true | test -f a \\| cat | - | UNKNOWN | 0 | 0 | 0 | - |
| C2 | nice | human | false | Is it nice? | - | UNKNOWN | 0 | 0 | 0 | - |

## Open decisions

- pick a name [assumption]

## Requirements

- must be short [src/a.ts:12]

## Design graph

x

## Links

- plan: p1

## Outcome

_open_
${extra}`

