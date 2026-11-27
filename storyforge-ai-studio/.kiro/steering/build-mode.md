---
inclusion: always
---
# Build mode

- Goal: ship the complete app fast. Prefer working features over exhaustive tests.
- Per task: write the code, then ONE check only (a single smoke test, or one manual run on the phone).
  Do not write large test suites, golden files or benchmarks.
- Run the existing test suites only at the end of each phase, not after every task.
- Do not update PROJECT_AUDIT_AND_ROADMAP.md or MASTER_ROADMAP.md after each task.
  Keep one short CHANGELOG.md line per task instead.
- Do not refactor working code unless the task needs it.
- Commit after each task with a clear message. Never force-push or delete data.
- Ask the owner only when a decision costs money, needs an account/API key, or deletes something.
- The task queue and its status live in docs/BUILD_PROMPTS.md.
