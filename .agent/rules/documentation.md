# Project Documentation

## Purpose and location

- `README.md` introduces the project, gives download and quick-start links, and points readers to the relevant guides. Keep detailed setup, architecture, interface, and maintenance explanations in their owning documents.
- `docs/` contains stable, maintained project references for users and contributors: usage, configuration, architecture, interfaces, development procedures, and upstream provenance. It is not a general dumping ground for anything produced during development.
- Write public documentation for human readers. AI instructions, task routing, permission rules, tool-call recipes, and reporting requirements belong in `AGENTS.md` or `.agent/rules/`, not in public guides.
- Dated plans, session summaries, investigation notes, temporary hypotheses, run logs, screenshots, benchmark receipts, and acceptance status belong in ignored `d-docs/`. Scratch material belongs in `.temp/`. Do not add public links to these locations or turn a temporary record into a permanent document by removing its date.
- A confirmed, lasting troubleshooting method or platform constraint may become documentation after its temporary narrative is removed. Keep the reproducible method, applicable conditions, and owning source; omit the session chronology.

## Content and maintenance

- Check changeable facts against current source, configuration, scripts, and direct callers. Do not copy an old report as evidence of current behavior. Remove obsolete content that no longer describes the project; do not preserve it as an alternate implementation guide.
- Give each subject one authoritative explanation. Merge repeated material into that document and use links elsewhere. Review the existing index and related documents before creating a new file.
- Keep versions, commands, paths, defaults, and interface contracts in their owning reference. Avoid hardcoded release badges and repeated SDK pins that drift. Release history belongs in `CHANGELOG.md`.
- Preserve copyright, license, exact upstream provenance, and the reasons for necessary local source patches. Retain valid unique information when consolidating documents.
- Check asset registrations and runtime readers before moving or deleting documentation. The bilingual editor guides are bundled application resources, not redundant copies to remove.
- Update the documentation index and inbound links when merging, renaming, or deleting a document. Do not replace obsolete files with empty stubs or redirects solely to preserve old filenames.

## Format and audience

- Provide matching Chinese and English versions of human-facing project documentation. Use `README.md` / `README.en.md` and `docs/<NAME>.md` / `docs/<NAME>.en.md`, with a language link at the top of each file. Preserve bundled editor guides' `_zh.md` / `_en.md` filenames and existing locale-based runtime selection; their language navigation can stay in the documentation index so the app does not display unsupported relative links. Keep facts, commands, examples, and meaningful limits equivalent, and update both versions together. Original third-party license texts retain their original wording.
- Use UTF-8 Markdown, one descriptive level-one heading, and a short opening that states the document's subject and scope. Use ordered heading levels without dates or progress labels in permanent section titles.
- Choose sections that fit the subject. Usage guides explain prerequisites, steps, and results; interface references describe inputs, outputs, and examples; architecture guides explain ownership and data flow; upstream records identify sources, licenses, and local deviations.
- Use connected, natural prose. Keep terminology and language consistent within a document. Write directly about the product or contributor procedure; omit conversation history, instructions to the agent, and claims about the editing process.
- Use lists for actual parallel items or procedures and tables for comparisons or mappings. Separate headings, paragraphs, lists, and code fences with blank lines. Label code fences with their language and use document-relative Markdown links for local references.
- Include technical detail where it helps the reader operate or maintain the project. Link to scripts and scenario definitions instead of copying their entire contents, enumerating every historical test, or reproducing generated output.

## Completion

- Review the resulting document with its source facts and necessary neighboring documents. For documentation-only changes, check UTF-8, Markdown structure, links, and diff consistency; do not add application tests, visual scenarios, or builds merely to validate prose.
- After writing or editing documentation, explain the reasons to the user: what was consolidated, what was removed as obsolete or temporary, what lasting information was retained, and why any new reference is needed. Put that explanation in the completion response, not in a public change diary.
