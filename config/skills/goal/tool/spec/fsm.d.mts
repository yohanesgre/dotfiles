// Types for the module `bend fsm.bend -o fsm.mjs` emits (gitignored; build it
// with `bun run fsm`). Values cross as `{$: "Constructor", ...fields}`; Nat is a
// number, Bool a boolean, String a string, List a Nil/Con chain.
// core/decide.ts is the only intended caller.

export type Tagged = { $: string; [field: string]: unknown }

declare const fsm: {
  decide(goal: Tagged, event: Tagged, actor: Tagged): Tagged
}
export default fsm
