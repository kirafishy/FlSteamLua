# Workspace and Upstream Sources

## Scope and ownership

- These rules apply to the whole repository, including local packages and scripts. Read and write source and documentation as UTF-8.
- Preserve unrelated dirty files, untracked files, and partial staging. Do not reset, stash, or overwrite another task's work to simplify a change.
- A request authorizes its implementation and necessary verification. Ask only when a material ambiguity, destructive effect, new authority, or scope expansion needs a decision; routine reversible work does not add an approval step.
- Commit, amend, push, branch creation, and history rewriting require existing explicit authorization. A check or review does not grant that authority or introduce a new approval requirement.
- Only the primary agent uses GitHub; requests are serial. Local read-only work may run in parallel. Builds that share Windows outputs run serially.
- Record the PID and output path of a process started for the task. Stop only that owned process or its children; never kill applications by name.

## Temporary files

- Derive the repository root from the checkout. Create `.temp/<task>/` before using it for helper scripts, fixtures, probes, logs, and temporary files.
- Set process-local `TEMP` and `TMP` to the task directory for builds, tests, debugging, and helpers. A wrapper restores inherited environment values in `finally`.
- `.temp/` and `d-docs/` remain Git-ignored. Leave standard tool-owned `build/` and `.dart_tool/` output in their normal locations.
- Never write a machine's account name, absolute checkout path, host name, or personal identifier into tracked source or documentation. Derive paths or use repository-relative examples.

## Fixed source reference

FlClash is the presentation reference at `deba70d80d2af509171f9c6465de9d14719f0399`. Its `plugins/prism_ui` is pinned to `cae9a43572bddb9b20b9350ef7fde3f434a758c7`. The complete vendored Prism package lives at `packages/prism_ui`; application extensions live at `packages/flapp_ui`.

Resolve the reference through Git's common directory so the command also works in a linked worktree:

```powershell
$referenceRoot = Join-Path (git rev-parse --path-format=absolute --git-common-dir).Trim() 'references/FlClash'
git -C $referenceRoot rev-parse HEAD
git -C (Join-Path $referenceRoot 'plugins/prism_ui') rev-parse HEAD
```

- Treat the reference checkout as source material. Do not edit it or silently advance it to a moving branch.
- Read the actual source and its dependencies before adapting a component. Screenshots show acceptance results; they do not define implementation details.
- Keep source, copyright, and SPDX notices on copied GPL-3.0 files. Record local upstream patches and why they are required; do not disguise a reimplementation as an upstream port.
- Public source and component records are [UPSTREAMS](../../docs/UPSTREAMS.md) and [UPSTREAM_COMPONENTS](../../docs/UPSTREAM_COMPONENTS.md).

## Documentation and final structure

- Keep stable product and contributor documentation in `docs/` under [documentation](documentation.md). Keep dated plans, audits, troubleshooting notes, and validation evidence in ignored `d-docs/`; public documentation must not link there.
- Root `AGENTS.md` holds short mandatory rules and routing. Put topic detail in this directory, with one authoritative explanation rather than copies that drift.
- Use an existing analyzer, formatter, or focused check for mechanical rules. Do not claim a rule is enforced by a test or hook that does not exist.
- Comments carry a non-obvious constraint, platform behavior, or local coupling. Prefer names and structure over narration; do not restate code, chronicle an edit, or retain commented-out code. Preserve license notices, generation markers, and tool directives.
- When replacing an implementation or materially changing responsibilities or dependency direction, read the final affected implementation and its necessary callers. Remove duplicate paths, obsolete branches, dead parameters, stale comments, and temporary diagnostics introduced by the work.
- Structural cleanup is limited to concrete problems this change introduces or worsens. Line count, stylistic uniformity, or a hypothetical future need is not a reason to widen the task.
- Final output states the result, meaningful checks, and real limits. Operational instructions belong in the appropriate rule or script, not repeated in delivered product content.
