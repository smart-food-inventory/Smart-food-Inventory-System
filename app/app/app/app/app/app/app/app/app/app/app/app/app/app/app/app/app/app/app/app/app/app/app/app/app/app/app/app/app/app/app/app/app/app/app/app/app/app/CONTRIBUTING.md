# Contributing

This is a graded team project with two subteams and a hard demo date. The process below exists so nobody's work disappears and `main` is always demoable.

## Branching model

```
main     always demoable. Protected. Never commit directly.
dev      integration branch. Feature branches merge here first.
feat/*   your working branches.
```

Branch naming: `<type>/<area>-<short-description>`

```
feat/firmware-barcode-uart
feat/app-inventory-list
fix/functions-date-regex-julian
docs/test-plan
```

Types: `feat`, `fix`, `docs`, `test`, `chore`, `refactor`.
Areas: `firmware`, `app`, `functions`, `docs`, `ci`.

## Commit messages

Conventional Commits. The scope is the area.

```
feat(firmware): queue scans to NVS when Wi-Fi is down
fix(functions): reject dates more than 5 years in the future
test(app): widget test for expiry badge colors
docs(requirements): add FR-13 household data isolation
```

Rules: imperative mood, under 72 characters on the first line, and if the commit closes an issue put `Closes #12` in the body. One logical change per commit — do not mix a refactor with a feature.

## Pull requests

Every change reaches `dev` through a PR. No exceptions, including for docs.

A PR is ready to merge when:

- [ ] It is linked to an issue
- [ ] CI is green
- [ ] At least one teammate has approved it
- [ ] New logic has tests, or the PR says why it does not
- [ ] Docs are updated if behavior changed
- [ ] The branch is rebased or merged up to date with `dev`

Cross-team PRs (firmware changing something the cloud consumes, or vice versa) need an approval from **the other team**. That is what `CODEOWNERS` enforces.

Squash-merge feature branches into `dev`. Merge-commit `dev` into `main` at each milestone so `main`'s history reads as a list of milestones.

## Review checklist

When reviewing, actually run it if you can. Then look for:

1. Does it do what the linked issue asked, and nothing else?
2. Are error paths handled — network failure, empty OCR result, missing product?
3. Are there magic numbers that should be named constants (thresholds, timeouts, buffer sizes)?
4. Does it log enough to debug during the demo, without logging user data?
5. Does it change the firmware/cloud contract? If yes, is `docs/05-data-model.md` updated?

Reviews are on the code, not the person. "This will null-deref if OCR returns an empty array" is a review comment. "Sloppy" is not.

## Issues and the board

Every unit of work is an issue. If it is not an issue it will be forgotten.

Labels:

| Label | Meaning |
|---|---|
| `area:firmware` `area:app` `area:functions` `area:docs` | Which subsystem |
| `type:feature` `type:bug` `type:chore` `type:research` | Kind of work |
| `priority:p0` `priority:p1` `priority:p2` | p0 blocks the demo |
| `blocked` | Waiting on someone or something else — say what in a comment |
| `good-first-task` | Small, self-contained, good for whoever is free |

GitHub Project board columns: **Backlog → Ready → In Progress → In Review → Done**. Move your own cards. An issue in "In Progress" with no commits for four days should be dropped back to "Ready" or handed off.

## Definition of done

A task is done when the code is merged to `dev`, tests for it pass in CI, the docs reflect it, and a teammate other than the author has seen it work.

## Weekly rhythm

- One 30-minute standup covering: what merged, what is blocked, what is at risk for the milestone.
- Anything blocked for more than one week gets escalated to the advisor. Do not sit on blockers — hardware lead times and Firebase quota issues have killed more senior projects than bad code.
