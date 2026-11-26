---
description: Turn a vague intent into a reviewable goal doc (intake, design graph, typed acceptance); stops at your approval
---

Load `goal` and follow it exactly: intake contract, grilling when information is short, duplicate check, design graph, typed acceptance, then REVIEW. Goal work ends when the user approves; it never plans, opens plans or executes. Every state change goes through the `goal` CLI.

After approval, plans are authored with `work-plans` (each `plan.md` carries `goal: <goal>`), and execution is the user's call: the default work-plans flow, or explicit `/orchestrate`. The verdict comes only from `goal verify`, which the last linked plan's close starts.

Goal: $ARGUMENTS
