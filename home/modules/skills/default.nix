{
  config,
  lib,
  pkgs,
  ...
}:
let
  # The manifest's `keep` list is the static set: the committed skills that
  # every host deploys (validate-skills.sh keeps it a subset of the directories
  # under config/skills). Hosts add server-only skills through
  # `dotfiles.skills.extra`, so those are not linked on every machine.
  manifest = builtins.fromJSON (builtins.readFile ../../../config/skills/sources.json);
  skillNames = manifest.keep;
  # shell-quoted list, interpolated into the activation script
  quotedNames = lib.concatMapStringsSep " " (n: "'${n}'") skillNames;

  # Extra skill directories (kept out of the static set, e.g. a server-only
  # skill living in another repo). Linked under the same no-clobber rule.
  # `"${p}"` keeps the Nix string context: `toString` would drop it, leaving a
  # store path in the activation script that nothing realizes or keeps, so the
  # link would be silently skipped. Do not route the path through
  # lib.escapeShellArg either — it calls toString internally. The link name
  # comes from the source path, not the copied store path (whose name carries
  # the hash prefix).
  extraLinks = map (p: {
    name = builtins.baseNameOf p;
    path = "${p}";
  }) config.dotfiles.skills.extra;

  extraLinkScript = lib.concatMapStrings (e: ''
    if [ -d "${e.path}" ] && { [ -L "$ROOT/${e.name}" ] || [ ! -e "$ROOT/${e.name}" ]; }; then
      ln -sfn "${e.path}" "$ROOT/${e.name}"
    fi
  '') extraLinks;

  # Canonical skills that must NOT be mirrored into ~/.claude/skills because
  # their name collides with a skill/command bundled in Claude Code itself
  # (/code-review, /claude-api, /steward). Mirroring them would shadow or
  # clash with the built-in.
  claudeSkip = [
    "code-review"
    "claude-api"
    "steward"
  ];
  claudeSkipList = " ${lib.concatStringsSep " " claudeSkip} ";
in
{
  options.dotfiles.skills.extra = lib.mkOption {
    type = lib.types.listOf lib.types.path;
    default = [ ];
    description = "Skill directories linked into ~/.agents/skills in addition to the committed set.";
  };

  config = {
    # ~/.agents/skills MUST be a real directory — never a store/repo symlink.
    # Why (bug fixed 2026-09-12): home.file targets under a symlinked root made
    # home-manager write THROUGH the link into the repo; combined with `-b backup`
    # it renamed every committed skill config/skills/<name> -> <name>.backup and
    # left circular self-symlinks. So the root is normalized BEFORE the file-writing
    # phase, and committed skills are linked as per-skill out-of-store symlinks
    # AFTER it — never via home.file.
    home.activation.skillsRoot = lib.hm.dag.entryBefore [ "writeBoundary" ] ''
      ROOT="$HOME/.agents/skills"
      if [ -L "$ROOT" ]; then
        rm -- "$ROOT"
      elif [ -e "$ROOT" ] && [ ! -d "$ROOT" ]; then
        rm -rf -- "$ROOT"
      fi
      mkdir -p "$ROOT"
    '';

    home.activation.skillsLinks = lib.hm.dag.entryAfter [ "writeBoundary" "skillsRoot" ] ''
      ROOT="$HOME/.agents/skills"
      SRC="$HOME/projects/dotfiles/config/skills"
      for name in ${quotedNames}; do
        [ -d "$SRC/$name" ] || continue
        # refresh committed skills' links; never clobber a real (npx-installed) dir
        if [ -L "$ROOT/$name" ] || [ ! -e "$ROOT/$name" ]; then
          ln -sfn "$SRC/$name" "$ROOT/$name"
        fi
      done${lib.optionalString (extraLinks != [ ]) "\n"}${extraLinkScript}
    '';

    home.activation.orchestrationH2HDependencies =
      lib.hm.dag.entryAfter [ "writeBoundary" "skillsLinks" "upstreamInstall" ]
        ''
          # Warn and skip, never `exit`: activation snippets share one script, so
          # exiting here would abort the whole switch, not just this step.
          SRC="$HOME/projects/dotfiles/config/skills/orchestration/runtime"
          BUN_BIN="$HOME/.bun/bin/bun"
          EFFECTIVE="$HOME/.agents/skills/orchestration/runtime"
          h2h_skip=""
          for required in package.json bun.lock command-center.ts; do
            if [ ! -f "$SRC/$required" ]; then
              h2h_skip="required runtime source is missing: $SRC/$required"
              break
            fi
          done
          if [ -z "$h2h_skip" ]; then
            if ! EFFECTIVE_REAL=$(${pkgs.coreutils}/bin/realpath -e "$EFFECTIVE" 2>/dev/null); then
              h2h_skip="installed runtime is missing: $EFFECTIVE"
            elif [ "$EFFECTIVE_REAL" != "$(${pkgs.coreutils}/bin/realpath -e "$SRC")" ]; then
              h2h_skip="installed runtime $EFFECTIVE_REAL differs from intended source $SRC; preserved skill directories were not overwritten"
            elif [ ! -x "$BUN_BIN" ]; then
              h2h_skip="bun is required to install pinned runtime dependencies"
            fi
          fi
          if [ -n "$h2h_skip" ]; then
            echo "orchestration H2H: $h2h_skip — skipping (continuing)" >&2
          else
            (cd "$SRC" && "$BUN_BIN" install --frozen-lockfile --ignore-scripts) \
              || echo "orchestration H2H: bun install failed (continuing)" >&2
          fi
          unset h2h_skip EFFECTIVE_REAL
        '';

    # goal CLI (config/skills/goal/tool): the only writer of a goal's state.
    # A wrapper like ~/.local/bin/ringle: pins the upstream bun and runs the
    # checkout directly, so the repo stays the source of truth.
    home.file.".local/bin/goal" = {
      executable = true;
      text = ''
        #!/bin/sh
        exec "$HOME/.bun/bin/bun" "$HOME/projects/dotfiles/config/skills/goal/tool/cli/main.ts" "$@"
      '';
    };

    # Build the goal tool's proven core. spec/fsm.mjs is gitignored: it is
    # compiled from spec/fsm.bend only after `bend PROOF.bend` prints
    # ALL PROOFS CHECK, so the code the CLI runs is the code that was proven.
    # A failed proof or a missing bun/bend keeps the previous fsm.mjs and warns.
    # Never `exit`: snippets share one activation script.
    home.activation.goalTool =
      lib.hm.dag.entryAfter [ "writeBoundary" "skillsLinks" "upstreamInstall" ]
        ''
          GOAL_TOOL="$HOME/projects/dotfiles/config/skills/goal/tool"
          BUN_BIN="$HOME/.bun/bin/bun"
          BEND_BIN="$HOME/.bend/bin/bend"
          if [ ! -f "$GOAL_TOOL/spec/fsm.bend" ]; then
            echo "goal tool: source missing at $GOAL_TOOL — skipping (continuing)" >&2
          elif [ ! -x "$BUN_BIN" ] || [ ! -x "$BEND_BIN" ]; then
            echo "goal tool: bun or bend missing — skipping build (continuing)" >&2
          else
            (cd "$GOAL_TOOL" && "$BUN_BIN" install --frozen-lockfile --ignore-scripts >/dev/null) \
              || echo "goal tool: bun install failed (continuing)" >&2
            # capture, not `| grep -q`: under pipefail an early grep exit can
            # SIGPIPE bend and fail the check even when the proofs pass
            goal_proof=$(cd "$GOAL_TOOL/spec" && BEND_NO_TELEMETRY=1 "$BEND_BIN" PROOF.bend 2>&1 || true)
            if case "$goal_proof" in *"ALL PROOFS CHECK"*) true ;; *) false ;; esac; then
              if (cd "$GOAL_TOOL/spec" && BEND_NO_TELEMETRY=1 "$BEND_BIN" fsm.bend -o fsm.new.mjs >/dev/null 2>&1 && mv -f fsm.new.mjs fsm.mjs); then
                echo "goal tool: proofs check, core compiled"
              else
                rm -f "$GOAL_TOOL/spec/fsm.new.mjs"
                echo "goal tool: compiling fsm.bend failed, keeping previous fsm.mjs (continuing)" >&2
              fi
            else
              echo "goal tool: proofs do not check, keeping previous fsm.mjs (continuing)" >&2
            fi
          fi
          unset GOAL_TOOL BEND_BIN goal_proof
        '';

    # Externalized skills install globally on every switch via `npx skills`
    # (-a universal from $HOME -> ~/.agents/skills). Upstream owns their content,
    # dotfiles owns the set. Idempotent (existing SKILL.md dirs skipped);
    # network-dependent, non-fatal on failure. Runs after the root is a real dir.
    home.activation.skillsSyncGlobal = lib.hm.dag.entryAfter [ "writeBoundary" "skillsLinks" ] ''
      SYNC="$HOME/projects/dotfiles/scripts/skills-sync.sh"
      if [ -x "$SYNC" ]; then
        echo "skills: syncing externalized skills globally (npx skills -> ~/.agents/skills)..."
        if bash "$SYNC" --global; then
          echo "skills: global sync done"
          if ! bash "$SYNC" --global --check >/dev/null 2>&1; then
            echo "skills: WARNING — externalized skills still missing; run: bash scripts/skills-sync.sh --global --check"
          fi
        else
          echo "skills: global sync failed (continuing)"
        fi
      fi
    '';

    # Claude Code reads only ~/.claude/skills (it ignores ~/.agents/skills), so
    # mirror the canonical root there as per-skill relative symlinks
    # (../../.agents/skills/<name>). Same rules as skillsLinks: the root stays a
    # real directory, real dirs (e.g. Paseo-managed paseo-*) are never
    # clobbered, and only links that point into ~/.agents/skills are pruned
    # (dangling = skill removed upstream; or now listed in claudeSkip).
    # Runs last so freshly npx-installed skills are picked up in the same switch.
    home.activation.skillsClaudeLinks =
      lib.hm.dag.entryAfter [ "writeBoundary" "skillsLinks" "skillsSyncGlobal" ]
        ''
          AGENTS_ROOT="$HOME/.agents/skills"
          CLAUDE_ROOT="$HOME/.claude/skills"
          SKIP='${claudeSkipList}'
          if [ -L "$CLAUDE_ROOT" ]; then
            rm -- "$CLAUDE_ROOT"
          fi
          mkdir -p "$CLAUDE_ROOT"
          linked=0
          for src in "$AGENTS_ROOT"/*/; do
            name="$(basename "$src")"
            [ -f "$src/SKILL.md" ] || continue
            case "$SKIP" in *" $name "*) continue ;; esac
            dest="$CLAUDE_ROOT/$name"
            if [ -L "$dest" ] || [ ! -e "$dest" ]; then
              ln -sfn "../../.agents/skills/$name" "$dest"
              linked=$((linked + 1))
            fi
          done
          for dest in "$CLAUDE_ROOT"/*; do
            [ -L "$dest" ] || continue
            case "$(readlink "$dest")" in
              ../../.agents/skills/* | "$AGENTS_ROOT"/*) ;;
              *) continue ;;
            esac
            name="$(basename "$dest")"
            if [ ! -e "$dest" ]; then
              rm -- "$dest"
              continue
            fi
            case "$SKIP" in *" $name "*) rm -- "$dest" ;; esac
          done
          echo "skills: mirrored $linked skills into ~/.claude/skills"
        '';
  };
}
