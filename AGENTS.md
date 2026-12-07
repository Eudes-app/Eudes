# Instructions for assistants working on Eudes

Before modifying this repository or reporting its delivery status, read and apply
[the Eudes workflow reporting skill](.agents/skills/eudes-development-cycle/SKILL.md).
If your tool does not discover skills automatically, open that file explicitly.

The skill in the current checkout is the canonical version for this revision.
Use it instead of an independently maintained personal copy. It defines the
three progress displays and the evidence needed to mark stages complete.

GitHub Actions owns execution and Kanban transitions. Reading this skill does
not authorize labels, workflow dispatches, installations, merges or project
changes. For execution details, consult [the delivery workflow documentation](docs/DELIVERY_WORKFLOWS.md)
and the current `.github/workflows/` files.

Single exception: an assistant may dispatch the dedicated merge workflow
(`.github/workflows/merge-pr.yml`, `workflow_dispatch`, input `pr_number`) for
one pull request at a time, and only after the repository administrator has
explicitly confirmed that exact action in the current chat session — one
confirmation per action, never a blanket approval. The confirmation stays in
the chat and is never published in the repository; the workflow records only a
neutral audit comment on the pull request. The assistant must not dispatch any
other workflow, merge directly, or change labels, branch protections or project
cards.

## Never publish personal data

This repository is public. Everything written here is readable by anyone and
stays readable after deletion. An assistant must never write a real person's
name, first name, e-mail address, postal address, phone number, Apple ID,
Apple Team ID, device identifier (UDID, serial), real private network address,
token or API key — not in code, documentation, comments, commit messages,
branch names, issue titles or bodies, pull request titles or bodies, review
comments, discussions, labels, screenshots or build artifacts.

- Refer to people and devices by neutral labels: "the maintainer", "the test
  iPhone", "a private LAN address". Use documented example values only, such as
  `192.168.1.20`.
- Identifiers read by automation come from GitHub Actions secrets or variables
  (`secrets.*`, `vars.APPLE_TEAM_ID`), never from a literal in a tracked file.
- Commit identity matters as much as content: use the GitHub noreply address,
  never a real mailbox. Author metadata is part of the published history.
- A screenshot is published content. Look at it before attaching it and remove
  anything identifying: names in the status bar, conversation content, server
  addresses, notches of account screens.
- If a real value has already been posted, rewrite the text so the value
  disappears and say so; apologising without replacing it leaves the leak in
  place. Deleting a comment is not enough when the value reached a commit.
- When a report needs to mention a defect involving such data, describe it
  ("the UDID of the test iPhone") instead of quoting it. Quoting it in a bug
  report reopens the leak the report is supposed to close.

The rule is enforced, not only written. `tools/check_personal_data.py` scans added
lines, whole files and free text; `.githooks/pre-commit` runs it before a commit
exists, and `.github/workflows/personal-data.yml` runs it on issue and pull request
text. Both report the category and the position, never the value found. Never bypass
the hook with `--no-verify` to publish a value the rule forbids; if a check is wrong,
fix the pattern in `tools/check_personal_data.py` and add a test instead.

Documented example values are allowed on purpose: `192.168.1.20`, RFC 5737 ranges
(`192.0.2.0/24`, `198.51.100.0/24`, `203.0.113.0/24`) and `users.noreply.github.com`.
A test file that must list private addresses declares `personal-data: allow-file` in
its first lines, with a reason.

## Commit and branch conventions

Commits follow Conventional Commits (issue #60):

- header: `<type>(<scope>): <subject>`; the scope is optional and kebab-case,
  e.g. `feat(modeles): ajouter un provider distant`
- allowed types: `feat`, `fix`, `docs`, `style`, `refactor`, `perf`, `test`,
  `build`, `ci`, `chore`, `revert`
- subject in French, imperative, no trailing period; keep it short and factual
- issue references go in the commit body (`Closes #60`), never in the header
- merge commits and GitHub-generated revert commits are exempt
- branches: `<type>/<slug-kebab>-<issue number>`, e.g. `feat/apple-contexte-utilise-59`

The rule is enforced, not only written: `.githooks/commit-msg` runs
`tools/check_commit_message.py` on the commit message before the commit exists
(same install pattern as the personal-data hook: `git config core.hooksPath .githooks`),
with unit tests in `tests/test_commit_message.py`. `--no-verify` remains the
deliberate escape hatch. The domain prefix ("Modèles : …") stays for pull request
titles; in commits the domain moves to the scope.

## Issue conventions

When creating an issue (including outside the GitHub web forms), apply the
matching title prefix from `.github/ISSUE_TEMPLATE/` when applicable, and choose
the repository label(s) that fit the situation:

- `bug`: defect or unexpected behavior (title prefixed with `[Bug] `)
- `enhancement`: new feature, improvement, or workflow/UX change (title prefixed
  with `[Amélioration] `)
- `documentation`: documentation addition or improvement (combine with
  `enhancement` and `[Amélioration] ` when it is a documentation improvement, or
  use `documentation` on its own for a documentation-only task)
- `accessibility`: accessibility barrier or improvement (VoiceOver, Dynamic Type,
  contrast, reduced motion — can be combined with `bug` or `enhancement`)
- `question`: clarification or open question that does not request a code change
  yet (no template prefix required)

Use only labels that already exist on the repository (do not invent new ones).

Never set workflow or validation labels (`à tester sur iPhone`, `validé iPhone`,
`iphone-requis`, `review-validée`) — those belong to the maintainer and delivery
workflows. Do not apply triage labels (`duplicate`, `invalid`, `wontfix`,
`good first issue`, `help wanted`) or change labels on existing issues or pull
requests without an explicit user request.

## Language

User-facing text is French. `README.md` and `docs/` are French. This file and
the skill are English so that assistants read them consistently. Keep commit
messages short and factual, in French.
