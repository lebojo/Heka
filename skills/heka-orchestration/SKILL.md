---
name: heka-orchestration
description: Orchestrate work through Heka when a task is large or has mechanical parts. Use when HEKA_INSTANCE is set (you are in a Heka terminal) and you consider delegating, or the user asks to split, parallelize or delegate work. It says when to hand a well-scoped task (search, bulk edit, migration, doc update, test sweep) to a child agent on a cheaper model (`heka agent create --model`) and keep your own model for decisions, architecture and review; how to split a big task into independent streams, one worktree and one agent each, without collisions (`heka worktree create --branch --group`); how to start an agent in a new worktree with a standalone prompt (checklist: goal, files, constraints, verification, what to leave behind); how to keep talking to children, which stay visible in Chat for the user (`heka agent send`, `wait`, `read`); and when not to orchestrate. Commands and options are documented in the `heka` skill.
metadata:
  version: "2"
---

# Orchestrating work with Heka

The `heka` skill documents the commands; this one says when and how to use them to share work between agents. Check first: `test -n "$HEKA_INSTANCE" && heka list`. `heka --help` is the reference for the installed version: read it when a command or option is refused.

You are the orchestrator: you keep the decisions, the architecture, the review and the integration. Children do well-scoped work and report back.

## When to delegate

Delegate a task when all of these hold:

- **It is well scoped.** You can state the goal, the files and the definition of done in a few lines, without your conversation.
- **It is mechanical or independent.** Searching a codebase, bulk renames and edits, migrations following a pattern you set, updating docs or translations, writing or fixing tests against a known behavior, running a test sweep and triaging failures, a first-pass review.
- **It takes a while.** Several minutes of work at least, or work that runs while you do something else.

Keep for yourself: decisions with trade-offs, architecture and API design, anything that needs the user's context, the final review of what children produce, and merging.

## Choosing the model

`heka agent create --model MODEL [--effort EFFORT]` picks the child's model and reasoning effort.

- Use the agent the user works with, and a cheaper model of it for mechanical tasks (for Claude, an alias such as `haiku` or `sonnet`). Keep the user's model, or a stronger one, for a child that reviews or designs.
- The ids are the ones of that agent's model menu in Heka's Chat. An id the agent doesn't offer is refused (`The agent doesn’t offer the model …`) and no child is created: try another id, or leave `--model` out to get the default.
- Lower `--effort` (values from the same menu, such as `low`) suits the most mechanical tasks.
- If the user named models or a budget, follow it. Never pick a more expensive model than the user's without asking.
- Without the native runtime (`heka terminal create` or `worktree create -- <agent> …`), pass the agent's own model option instead, for example `claude --model haiku "<prompt>"`.

## Splitting a big task

Split only along seams where streams don't touch the same files.

1. **Plan the streams yourself.** List them with the files each one owns. If two streams must edit the same file, merge them, or do that part yourself before or after.
2. **Watch the shared files.** Lockfiles, project files (`*.xcodeproj`, `package.json`), generated code, string catalogs, migrations and changelogs collide even when the code doesn't. Give each to one stream, or edit them yourself when integrating.
3. **Set the base.** `worktree create` branches from the HEAD of the project's main folder, not from your worktree. Commit what the children need first and make sure it is on that HEAD, or push a branch and pass its name to `--branch`.
4. **One worktree per stream, one agent per worktree.** Never two writing agents in the same worktree. A reviewer that only reads may share it (`heka terminal create` or `heka agent create --mode plan` in that worktree).
5. **Group them.** Pass the same `--group NAME` to every `worktree create` of the task, so the user sees them together in the sidebar.
6. **Plan the integration.** Decide the merge order, and whether streams depend on one another. A stream that needs another's result starts after it is merged, not in parallel.

## Worktree and child agent in one move

The child doesn't see your conversation. Its prompt must stand alone:

- [ ] **Goal**: what to do and why, in one or two sentences, and what is out of scope.
- [ ] **Context**: the relevant files and folders, the existing patterns to follow, decisions already made.
- [ ] **Constraints**: the files it must not touch (other streams own them), conventions, the repository's agent instructions to read (`AGENTS.md`, `CLAUDE.md`), no push, no merge, no release.
- [ ] **Verification**: the exact build, lint and test commands to run, and what counts as passing.
- [ ] **What to leave behind**: commits on its branch, with the message convention; a short final summary of what changed, what was verified and what is left or uncertain.
- [ ] **When to stop and ask**: ambiguity, a failing test outside its scope, a need to touch another stream's files.

With the native runtime (preferred, the child shows up in Chat):

```sh
CREATED=$(heka worktree create --branch feat/api-tests --group "API tests")
WT=$(jq -r .worktreeID <<<"$CREATED"); WT_PATH=$(jq -r .path <<<"$CREATED")
CHILD=$(heka agent create --agent claude --model haiku --worktree "$WT" --name "API tests" --stdin <<'EOF' | jq -r .terminalID
Goal: add unit tests for every public function of Sources/API/Client.swift. Don't change the client itself.
Context: follow the style of Tests/APITests/SessionTests.swift; mocks live in Tests/Mocks.
Constraints: only edit files under Tests/APITests. Read AGENTS.md first. Don't push.
Verify: swift test --filter APITests must pass.
Leave behind: commits on this branch (test(api): …), then reply with a summary: tests added, results, anything left.
Stop and ask if a function can't be tested without changing the client.
EOF
)
```

`worktree create` also opens a shell terminal in the new worktree (its `terminalID` in the reply); close it with `heka terminal close` if nobody needs it.

If `heka agent create` replies that the native runtime is off, the worktree already exists: start the agent in a terminal there, `heka terminal create --worktree "$WT" --name "API tests" -- claude --model haiku "<standalone prompt>"`. When you already know the runtime is off, one command creates the worktree and starts the agent in its terminal:

```sh
heka worktree create --branch feat/api-tests --group "API tests" -- claude --model haiku "<standalone prompt>"
```

Tell the user what you started: the worktrees, the children, their models and their tasks.

## Keeping children independent

A child started with `heka agent create` is its own Chat session, not a background job:

- The user sees it in Chat, answers its approvals on the Mac or a paired iPhone, and can talk to it directly, at any time, independently of you.
- You can talk to it too, as long as it lives: keep its `terminalID` (or find it again in `heka list`) and use `heka agent send`, `wait` and `read`.

Follow-up loop:

```sh
heka agent wait --terminal "$CHILD" --timeout 600
heka agent read --terminal "$CHILD" --reply
git -C "$WT_PATH" log --oneline main..HEAD
heka agent send --terminal "$CHILD" --enter -- "Two tests assert on the wrong error. Fix them, run the tests again, commit, and summarize."
```

- `wait` returns when the turn ends or when the child asks for an approval (`turn: awaitingApproval`). You can't answer approvals: tell the user which child waits and why, then wait again.
- Before sending, check that the child is idle (`turn: idle`) and that the user isn't in the middle of a conversation with it (`heka agent read --messages 5`). Don't override what the user told it.
- Review each child's work with your own model: read the diff (`git log`, `git -C <path> diff main...`), run the verification yourself if it matters, and send precise follow-ups rather than redoing the work.
- Several children: run `wait` on each in turn with a short `--timeout`, and handle whichever finished.
- Close a child (`heka agent close`) once its work is collected and the user has no use for it. Ask before closing one the user talks to. Delete a worktree only once its branch is merged and the user agrees (see the `heka` skill).

## Reporting back, questions and the task board

Prefer messages to sleeping on `terminal wait` and scraping `read`. Messages, `ask` and the task board need a child that runs in a terminal (`heka terminal create` or `worktree create -- <agent> …`): a child started with `heka agent create` (native runtime) has no `HEKA_TERMINAL_ID`, so for it use `heka agent wait` and `read` instead. Put this in every child prompt: "When finished, run `heka message send --to parent --kind done -- "<summary>"`. If you are blocked or need a decision, run `heka ask -- "<question>"` (it waits for the answer) instead of guessing."

- Wait for any child's report with `heka message wait --kind done --timeout 600`, or `--from <terminalID>` for one child; the report is in `received.text`. Answer a child's question: `heka message inbox --unread`, then `heka message reply --to <id> -- "<answer>"`. Add `--nudge` only to wake an idle child agent.
- Plan the streams on the board: `heka task create --title … [--depends-on <id>] --assign <child terminalID>`, one task per stream, with dependencies where one waits for another. Give each child its task UUID in its prompt and ask it to `heka task update <id> --status running`, then `done --note "<summary>"`.
- `heka task wait --all --any --timeout 600` returns when a stream finishes and lists the `unblocked` tasks: start those next, in a loop, until every task is done.
- Put decisions that need the human (merge, release, a risky migration) behind `heka task create --title "Merge the API stream?" --gate` and `task wait` for it: the user approves or rejects in Heka, with a note you read in `tasks`.
- Do not use `ask --to user` for what you can decide or find out yourself.

## When not to orchestrate

- The task is small enough to do yourself. Each child costs the user attention and usage, and you still pay for writing its prompt and reviewing its work.
- You can't write a standalone prompt without pasting most of your conversation: the task isn't well scoped yet. Do it yourself, or scope it first.
- The streams share most of their files, or each step depends on the previous one: split work would collide or wait. Do it sequentially.
- The user did not ask for parallel work and the task is not clearly separable. Propose the split, with the models, before starting.
- The cheaper model would likely get it wrong (subtle design, unfamiliar code, security-sensitive changes): the review and rework cost more than doing it on a stronger model.
- Don't nest: a child should not start its own children unless its prompt allows it.
