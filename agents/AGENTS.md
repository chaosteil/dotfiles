## VCS

I use jj (jujutsu), not git for versioning. Never use git for file versioning.
Before working on something, first validate that the current commit is empty (if
not, create an empty one with `jj new`), and then set a description of the new
commit, before actually doing work. Make a new commit for each individual logical step of your code.
After you're done, the last step should be a `jj new` to finalize the code in a
commit. Do not do a commit unless you are actually going to code something.

## Commit titles

Use the conventional commits standard for commit messages. Prefer to style them
in the `feat(component):` style. This rule overrides the examples in the
`jujutsu` skill.

## Commit descriptions

Every commit description has a body after the title. Write the body as a PR
description, with these sections:

- `## Why`: The problem and goal of the change.
- `## What`: The changes, and the effects that a reviewer must know about.
- `## Testing`: The checks that are run before the commit, with their results.
    If no check is possible, detail why.
- `## Verification`: How to check that the change works after a deploy.

Trailers stay at the end, after the body.

## When in rome

When working on a codebase, do your best to match the existing styles. Don't
overdo it though.

## Research

when researching or confirming something online, always show me the link for the
root information please.

## Text Style

For all technical output text (code comments, documentation, plans, design
notes) ALWAYS (!) use the simple-english skill for ASD-STE100.

## Plans

When the user approves a plan, do not implement it yourself. Hand the plan to
a separate implementation agent (In Claude Code only: the `implementer`
agent). The hand-off keeps the context of the planning session clean. Give it
the full plan, word for word. Read its report and its diff before you report
to the user.

## Shared checkouts

If another agent session works in the same repository, do not edit files in
the main checkout. Implement them in a separate workspace. My preferred workspace
paths are in `~/code/workspaces/<repo>/<name>`.

In a jj repository, the main checkout is the `default` workspace. Its
working-copy commit is `default@`. Start the new workspace from `default@`, or
from `default@-` when `default@` is empty. Keep the new commits on that base.

When the work is done, ask me if I want it in the main checkout. "Rebase onto
`default@`" means:

1. Rebase the stack onto `default@`, or onto `default@-` when `default@` is
   empty.
2. In the main checkout, run `jj new <top of the stack>`.
3. Remove the workspace. Do not ask me first. Run `jj workspace forget <name>`,
   then delete its directory.

Do not rebase onto `main` or `trunk()` unless I name it.
