---
id: migrate-original-milestone-plan-into-docket
title: Migrate original milestone plan into docket
status: ready-for-agent
priority: P2
owner: human
owner_type: human
agent_id: null
tags: [maintenance]
created_at: 2026-06-29
closed_at: null
---

## Context

The repository previously tracked planning in `tasks-original/` as milestone
plans plus one Markdown file per task. Docket has now been installed under
`tasks/`, and the project should read as if Docket was the task system from the
start.

## Objective

Import the full `tasks-original/` roadmap into Docket issues, preserving task
IDs, milestone grouping, dependencies, acceptance criteria, implementation
notes, open questions, and research references.

## Constraints

- Use `./task` for task lifecycle state changes.
- Do not mutate generated Docket state by hand.
- Preserve the original roadmap semantics rather than rewriting the plan.
- Keep unrelated application changes out of the migration.

## Acceptance Criteria

- [ ] Every task file under `tasks-original/milestones/` has a corresponding
      Docket issue.
- [ ] Docket issue IDs preserve the original lowercased task IDs, such as
      `m00-t01`.
- [ ] Milestone context from each `PLAN.md` is represented in Docket.
- [ ] Docket root docs describe this repository's scopes and workflow, not the
      installer defaults.
- [ ] `./task lint` and `./task list --json` succeed after migration.

## References

- `tasks-original/README.md`
- `tasks-original/milestones/`

## Notes
