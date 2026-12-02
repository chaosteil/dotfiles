#!/usr/bin/env bash
# PostToolUse hook for ExitPlanMode. The user approved the plan. Tell Claude
# to hand the implementation to the implementer agent, and to isolate the
# work when other agents share the repository.
set -euo pipefail

input=$(cat)
list=$(agent-neighbours <<<"$input")

isolation="No other agent works in this repository. Run the implementer in this checkout."
if [ -n "$list" ]; then
  isolation="Other agents work in this repository:
$list
Start the implementer with isolation: worktree. In a Jujutsu repository, use default@ as its base, or default@- if default@ is empty. Do not edit files in this checkout."
fi

context="The user approved the plan. Do not implement it yourself.

1. Start the \`implementer\` agent with the Agent tool. Put the full plan in the prompt, word for word. Add the repository path and the test commands.
2. $isolation
3. Start one implementer for the whole plan. Do not split the plan across agents.
4. When the implementer reports, read its report and its diff. Then report the outcome to the user in a few sentences.
5. If the implementer used a separate workspace, ask the user before you integrate its commits."

jq -n --arg c "$context" \
  '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $c}}'
