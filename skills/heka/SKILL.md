---
name: heka
description: Drive the Heka macOS app with the `heka` CLI. Use when HEKA_INSTANCE is set (you are in a Heka terminal) or the user asks to use Heka. Use it to start another agent in parallel on its own branch (`heka worktree create`), ask another agent for a review in the same worktree (`heka terminal create`), start a child agent on Heka's native runtime, visible in Chat with its approvals (`heka agent create`), run a long process (dev server, watcher) in a visible terminal, send text or keys to another agent's terminal, read or wait for its reply (`heka terminal send|read|wait`), close a terminal (`heka terminal close`), message or ask a parent/child agent, share tasks (`heka message|ask|task`), group worktrees in the sidebar (`heka worktree create --group`, `heka group`), add a project, list projects, worktrees and terminals, or delete a worktree once its branch is merged (including your own when asked to merge and delete). Prefer it over raw `git worktree add`, background jobs or a new shell when Heka is running.
metadata:
  version: "44"
---

# Heka CLI

Heka is a macOS app that organizes projects, Git worktrees and terminals in a sidebar. Every terminal it opens has the `heka` command in its PATH and these variables:

| Variable | Meaning |
| --- | --- |
| `HEKA_INSTANCE` | Set only inside a Heka terminal. |
| `HEKA_CLI` | Absolute path of `heka`, for shells that reset PATH. |
| `HEKA_PROJECT_ID`, `HEKA_WORKTREE_ID`, `HEKA_TERMINAL_ID` | The context of the current terminal. |
| `HEKA_WORKSPACE_ID` | Set only in the floating terminal of a local workspace: `heka` then sees that workspace's projects instead of This Mac's. |

The floating terminal (⇧⌘T) belongs to no project and does not set the last three variables: as outside Heka, the project and worktree come from the current directory (in a local workspace, `HEKA_WORKSPACE_ID` keeps `heka` in that workspace).

Check first: `test -n "$HEKA_INSTANCE" && heka list`.

`heka` writes its requests to `~/Library/Application Support/Heka/Instances`, outside the folders an agent sandbox lets you write to. If your shell commands run in a sandbox, `heka` fails with a `message` about it: run it outside the sandbox (request the escalation your tool offers) instead of looking for a workaround. `HEKA_CLI` contains a space: always quote it (`"$HEKA_CLI" list`).

Outside a Heka terminal, `heka` works only if the user installed it in their PATH (Settings → Agents) and Heka is running. The project and worktree then come from the current directory when it belongs to a project open in Heka; otherwise pass `--project UUID` from `heka list`. Do not use it outside Heka unless the user asked.

This skill may be newer or older than the installed app. `heka --help` is the reference for the installed version: read it when a command or option is refused.

## When to use it

- **Parallel work on another branch.** A self-contained task that should not touch the current working tree: `heka worktree create --branch <branch> -- <agent> "<prompt>"`.
- **Review or second opinion.** Another agent reads the current worktree: `heka terminal create --name Review -- <agent> "<prompt>"`.
- **Child agent in Chat.** When the user turned on the native runtime for that agent (Settings → Agents), `heka agent create --agent <agent> --name "Review" -- "<prompt>"` starts it like a Chat session: the user sees it in Chat, with its tools and approvals, and can answer on the Mac or on a paired iPhone.
- **Follow-up with a child.** Reply to a child that waits for input, ask it to fix its findings, or collect its result: `heka terminal send`, `wait` and `read` with the `terminalID` returned at creation.
- **Long-running process.** A dev server, test watcher or log tail that the user should see: `heka terminal create --name "Dev server" -- npm run dev`, instead of a background job in your own shell.
- **Orchestration.** To decide what to delegate, which cheaper model to give a child, how to split a big task across worktrees and how to keep working with the children, follow the `heka-orchestration` skill.
- **Cleanup.** Close the child terminals whose work is collected. Delete a worktree whose branch is merged into the main branch, after the user agrees, or your own worktree as your last action when the user asks you to merge and delete it.

## When not to use it

- The task is small enough to do yourself. Each child agent costs the user attention and usage.
- The user did not ask for parallel work and the task is not clearly separable. Propose it first.
- The child would only do a few seconds of work: doing it yourself is faster than sending, waiting and reading.

## Commands

```sh
heka list
heka project add /path/to/project
heka terminal create [--name NAME] [--project UUID] [--worktree UUID] [-- COMMAND ARGS…]
heka worktree create --branch BRANCH [--name NAME] [--project UUID] [--group UUID|NAME] [-- COMMAND ARGS…]
heka worktree delete --worktree UUID [--delete-branch [--force-branch]] [--force]
heka terminal send --terminal UUID [--enter] (-- TEXT… | --stdin)
heka terminal send --terminal UUID --key KEY [--key KEY…]
heka terminal read --terminal UUID [--lines N | --reply | --messages N]
heka terminal wait --terminal UUID [--idle SECONDS | --exit] [--timeout SECONDS]
heka terminal close --terminal UUID [--force]
heka agent create --agent claude|codex|copilot|opencode [--name NAME] [--model MODEL] [--effort EFFORT] [--mode MODE] [--project UUID] [--worktree UUID] [-- PROMPT… | --stdin]
heka agent send|read|wait|close …   # same as heka terminal send|read|wait|close
heka group create --name NAME [--project UUID] [--worktree UUID…]
heka group add --group UUID|NAME --worktree UUID [--worktree UUID…]
heka group remove --group UUID|NAME --worktree UUID [--worktree UUID…]
heka group delete --group UUID|NAME
heka browser open --url URL [--worktree UUID]
heka browser list [--worktree UUID]
heka browser navigate --pane UUID --url URL
heka browser reload|read|close --pane UUID
heka browser screenshot --pane UUID --output FILE.png
heka browser eval --pane UUID -- JAVASCRIPT
heka message send --to parent|user|UUID [--kind info|question|done|blocked] [--thread UUID] [--nudge] (-- TEXT… | --stdin)
heka message inbox [--terminal UUID] [--unread] [--thread UUID]
heka message wait [--from parent|user|UUID] [--kind KIND] [--timeout SECONDS]
heka message reply --to MESSAGE_UUID [--nudge] (-- TEXT… | --stdin)
heka ask [--to parent|user|UUID] [--timeout SECONDS] [--nudge] (-- QUESTION… | --stdin)
heka task create --title TEXT [--depends-on UUID…] [--assign TERMINAL_UUID] [--gate]
heka task list [--tree]
heka task update UUID [--status pending|running|blocked|done|failed] [--note TEXT]
heka task wait (UUID… | --all) [--any] [--timeout SECONDS]
```

- Without `--project` or `--worktree`, commands target the current project and worktree. `--project` alone targets that project's main folder; `--worktree` alone finds its project.
- `heka list` prints the whole workspace as JSON: `projects[].id`, `projects[].path`, `projects[].worktrees[]` with `id`, `name` (the branch), `path`, `isPrimary`, `groupID` and `terminals[]`, and `projects[].worktreeGroups[]` with `id` and `name`.
- `--format toon|json` (anywhere before `--`) or `HEKA_FORMAT=toon|json` chooses how replies are printed; the flag wins over the variable, and JSON is the default. TOON (toonformat.dev) is a compact, lossless notation of the same data: use it when you read a reply yourself, as it needs fewer tokens than JSON for arrays of uniform records such as `terminal read --messages N` (about 20 % fewer in our measures). On the deeply nested `heka list` it is about as long as JSON, so choose it by reply, not by rule. Keep JSON, the default, for scripts and `jq`. Both formats carry the same fields, with keys in a stable order (`ok`, `message`, `id`, `name`, then alphabetical), and errors are printed in the chosen format. Example of `heka --format toon list`:

```
ok: true
workspace:
  projects[1]:
    - id: 2D1A0E5B-0003-4000-8000-000000000003
      name: Heka
      path: /Users/me/Heka
      worktreeGroups: []
      worktrees[1]:
        - id: 2D1A0E5B-0004-4000-8000-000000000004
          name: Principal
          isPrimary: true
          path: /Users/me/Heka
          terminals[1]{id,name,hasCustomName}:
            2D1A0E5B-0006-4000-8000-000000000006,Server,true
```

  `key[N]{a,b}:` opens an array of N objects with the fields a and b, one row per object; `key[N]: x,y` is an array of N values; indentation nests objects; a string is quoted only when it would be ambiguous.
- Every other command prints `{"ok": true, "projectID": …, "worktreeID": …, "terminalID": …, "path": …}`. On failure: `{"ok": false, "message": …}` and a non-zero exit code. Read `message` and fix the call instead of retrying blindly.
- Worktree groups sort a project's worktrees in the sidebar. `worktree create --group NAME` puts the new worktree in that group, created if needed: use it when the user wants several worktrees (e.g. one per PR of a stack) together. A group given by name is looked up in the project of the given worktrees, or the current one; a UUID works anywhere. The main folder can't be grouped. Group names are unique in a project and compared without case: `group create` reuses a group of the same name in the project instead of making a duplicate; `--name` is always a name, even when it looks like a UUID. Without `--worktree`, `group create` makes an empty group in the project (the current one by default) and moves no worktree, not even the current one: pass `--worktree UUID` to fill it. If `worktree create --group` creates the worktree but can't put it in the group, it still replies `ok: true` with the new worktree and a `message` saying so: check for that `message` and run `heka group add`. `group delete` keeps the worktrees. Group commands reply with `groupID`.
- `heka browser open` shows a page (usually the dev server you started) in a browser pane beside the terminals and replies with `browser.paneID`. Like every creation by an agent, it changes neither the selected terminal nor the focus of any window: the pane is added to the worktree's layout and appears when the user shows it. `--url` takes `localhost:3000`, `example.com` or a full http(s) URL; nothing else (no `file:`, no search words). Only scheme, host, port and path are kept: a query string or fragment is dropped (they can hold tokens), so open the base page and navigate inside it. `localhost` means the Mac. The browser belongs to This Mac: from a container environment every `heka browser` command is refused (“The browser belongs to this Mac: agents in a container environment cannot use it.”), so do not use it there; ask the user to look at the page themselves. The page loads only while its pane is on screen: `read`, `screenshot`, `eval` and `reload` fail with an explanation for a hidden pane (ask the user to select the worktree), `navigate` keeps the address for later. `read` returns `browser.url`, `title`, `isLoading`, `failure` (for example nothing listening on the port) and `text`, the visible text (20,000 characters at most). `screenshot` writes a PNG that must be a new or existing `.png` file inside your worktree. `eval` runs the script as the body of an async function (use `return`); it is refused unless the user turned on “Let agents run JavaScript in browser panes” in Settings, so prefer `read`. `browser list` lists the panes of the current worktree (all of your environment's when run outside a worktree). The user can also pick an element in the pane (Design Mode) and send it to your composer: it arrives as a block with the page URL, CSS selector, HTML and styles.
- If a command times out after 120 seconds (`terminal wait`: its `--timeout` plus 30 seconds), the operation may still finish: run `heka list` before trying again.

## Starting a child agent

- Everything after `--` is passed verbatim, without shell interpretation: no `&&`, pipes, globs or `$VAR`. For shell syntax, use `-- sh -c '…'`.
- The terminal runs that command and nothing else. It ends when the command exits.
- Use the agent the user works with (`claude`, `codex`, `copilot`, `opencode`). Ask if unsure. Do not add permission-bypass flags unless the user asked for them.
- The child does not see your conversation. Write a prompt that stands alone: goal, relevant files, constraints, how to verify, and what to leave behind when done (commits on its branch, a summary file).
- Give terminals a short `--name`, and tell the user what you created: new terminals open in the background, without taking the focus.

## Worktrees

- `worktree create` opens an existing branch as it is. Otherwise it creates the branch from the HEAD of the project's main folder, not from the current worktree. The child does not get your uncommitted changes: commit them first, or push the branch and pass its name.
- A branch already checked out elsewhere is refused.
- Worktrees share the repository, so you can follow the child's work with `git log <branch>` or `git -C <path> status` and `git -C <path> diff`, using the `path` returned at creation.

## Starting a child agent

Prefer `heka agent create` when the user enabled the native runtime for that agent: the sub-agent runs on Heka's runtime, not as a process nested in a terminal, and shows up in Chat with its approvals. If it replies that the native runtime is off, fall back to `heka terminal create -- <agent> "<prompt>"`. `--agent` is required; `--mode` picks the agent's mode as in the Chat composer (Claude `default`, `acceptEdits`, `plan`; Codex `readOnly`, `workspace`; Copilot `interactive`, `plan`, `autopilot`; OpenCode its primary agents such as `build` and `plan`), for example `--mode plan` for a read-only exploration. The prompt after `--` (or `--stdin`) is optional and sent once the agent has started. Permissions follow the user's setting; you can't bypass them. The reply adds `agent` and `sessionID` to the usual `terminalID`. `heka agent send`, `read`, `wait` and `close` are the `heka terminal` commands of the same names:

```sh
CHILD=$(heka agent create --agent claude --name Review -- "Review the changes" | jq -r .terminalID)
heka agent wait --terminal "$CHILD" --timeout 600
heka agent read --terminal "$CHILD" --reply
heka agent send --terminal "$CHILD" --enter -- "Fix the findings, then commit."
```

`agent wait` returns when the turn ends or the agent asks for an approval (`turn: awaitingApproval`): the user answers it in Chat, then wait again.

## Talking to another terminal

Address a terminal with the `terminalID` returned by `terminal create` or `worktree create`, or found in `heka list`. These commands work on any terminal of the workspace, not only the ones you created. `send` and `wait` refuse your own terminal (`HEKA_TERMINAL_ID`); `read` and `close` accept it.

```sh
heka terminal send --terminal "$CHILD" --enter -- "Fix the findings of your review, then commit."
heka terminal wait --terminal "$CHILD" --idle 10 --timeout 110
heka terminal read --terminal "$CHILD" --reply
```

- `send` types the text into the terminal, as if on its keyboard. With `--enter`, it is submitted as one message, multi-line text included, like pressing Return in Claude, Codex, Copilot or OpenCode. Without `--enter`, the text is typed but not submitted. `--enter` alone presses Return, for example to accept a default choice. The text after `--` is joined with spaces and sent verbatim; for a long or multi-line message, pipe it with `--stdin` (`heka terminal send --terminal "$CHILD" --enter --stdin < prompt.md`). 64 KB at most.
- `--key` presses keys one after the other, in order: `enter`, `escape`, `tab`, `shift-tab`, `backspace`, `delete`, `space`, `up`, `down`, `left`, `right`, `home`, `end`, `page-up`, `page-down`, `ctrl-a` … `ctrl-z`. Use it to interrupt a child (`escape` for Claude, Codex and Copilot; `ctrl-c` for most other programs) or to move in a menu (`--key down --key enter`). It can't be combined with text: send the text in another command.
- `wait` returns once the terminal has printed nothing for `--idle` seconds (5 by default), counted from the call, or with `--exit` once its command has exited. An agent that works shows a spinner or a timer, so a quiet terminal usually means it finished or waits for an answer. It gives up after `--timeout` seconds (120 by default, 3600 at most) with `ok: false` and the current state. Keep `--timeout` below the time limit of your own shell tool, and call `wait` again if needed.
- `read --reply` returns in `output` the agent's answer to the last message it received, as plain text without the screen around it: menus, spinners and tool output are left out. It works for Claude, Codex, Copilot and OpenCode once the agent has recorded its conversation, and fails with a `message` otherwise. Prefer it to read a child's result.
- `read --messages N` returns the last N messages of the conversation (200 at most) in `messages`, each with `kind` (`input`, `assistant`, `tool` or `notice`), `text`, and for tools `title` and `toolState`.
- `read` alone returns the last `--lines` lines of the screen (50 by default, 10,000 at most) in `output`, wrapped lines joined. Use it for programs other than these agents, and to see what the child shows right now: a permission prompt or a menu appears on the screen, not in `--reply`.
- Each reply includes `running`, `exitCode` once the command has exited and, for a recognized agent, `agent` and `status` (`working`, `ready` or `waitingForInput`). `agent` is `claude`, `codex`, `copilot` or `opencode` (the agents with a chat and a native runtime), or the id of one of the other coding agents Heka recognizes in a terminal: `amp`, `antigravity`, `auggie`, `autohand`, `cline`, `codebuddy`, `codebuff`, `command-code`, `continue`, `crush`, `cursor`, `devin`, `droid`, `freebuff`, `gemini`, `goose`, `grok`, `hermes`, `kilocode`, `kimi`, `kiro`, `mimo`, `mistral-vibe`, `oh-my-pi`, `pi`, `qwen`, `rovo-dev`, `zcode`. A custom agent added by the user appears as an object with `id` (`custom.…`) and `name`. For these other agents, `status` comes from the screen (output in the last two seconds is `working`), `read --reply` and `--messages` are not available, so `read` the screen; `heka agent create` only starts the four native runtimes.
- **Native runtime agents.** A reply with `native: true` is an agent that Heka runs in its native runtime (started from Chat with the experimental setting on). For it, `send --enter` delivers the text as a chat message; text sent without `--enter` is kept as a draft and the next `--enter` (or `--key enter`) sends it with any new text as one message, never to the shell. `--key escape` or `ctrl-c` interrupts its turn, `backspace`, `space` and `tab` edit the draft, and other keys are refused. `read --reply` and `--messages` read Heka's own transcript, and `wait` returns when its turn has ended or when it asks for an approval, however long a tool stays silent; with `--idle N`, it then also waits until the runtime has reported nothing for N seconds. The reply adds `turn` (`running`, `idle` or `awaitingApproval`), `outcome` of the last turn (`completed`, `failed` or `interrupted`), `turnError` and, while it waits, the `approval` title. You can't answer its approvals from the CLI: tell the user to answer in Heka's Chat. A slash command that the agent shows as a menu in its own interface (`/skills`, `/mcp`, `/agents`…) opens a panel in Heka's Chat instead of starting a turn: the reply then adds `panel` (its title), `wait` returns at once, and only the user can work in that panel, so don't wait for a reply. `--exit` keeps its meaning (the terminal's command has exited).
- Typical loop: `send --enter`, `wait --idle 10` (for a native agent, plain `wait` is enough), `read --reply`, decide; if `status` is `waitingForInput`, `read` the screen to see the prompt. Check `status` and the output before sending again: a message typed while the child is working is queued or mixed with its input, depending on the agent.
- Only send what the user asked for or what the task clearly calls for. Never approve a child's permission prompt, or answer for the user, unless they asked you to; report the prompt to them instead.
- To send the same message to several children, run `send` once per terminal.
- Sending to a terminal that has exited fails: create a new one, or resume the agent there.
- `close` stops the terminal's processes and removes it from the sidebar. Without `--force`, it refuses while the terminal's agent is `working`. It also refuses, even with `--force`, while a pane beside the terminal (a file or diff opened in a split by the user) has unsaved edits: tell the user instead of retrying. Close the terminals you created once their work is collected; ask the user before closing one you didn't create, and before using `--force`. Closing your own terminal (`--terminal "$HEKA_TERMINAL_ID"`) replies first, then stops you: make it your last action.

## Automations

An automation sends a prompt to an agent on a schedule or when something happens in a repository. Manage them with `heka automation`; the user also sees them in **Window → Automations**.

```sh
heka automation create --name "Nightly deps" --daily 03:00 --agent claude --catch-up -- "Update the outdated dependencies and open a PR."
heka automation create --name "Triage" --on issue-label=bug --main-folder --stdin < prompt.md
heka automation list
heka automation run --automation "Nightly deps"
heka automation history --automation "Nightly deps" --limit 5
heka automation update --automation "Nightly deps" --disable
heka automation delete --automation "Nightly deps"
```

- A trigger is exactly one of `--every 30m|6h|1d` (5 minutes to 7 days), `--daily HH:MM`, `--weekly mon,fri@08:15` (times in the Mac's time zone) or `--on pr-opened|check-failed|issue-label=LABEL` (polled from GitHub’s API with the sign-in of `gh`, or through `glab`, every few minutes while Heka is open; each event runs once; `issue-label` fires when the label is added to a GitHub issue, and on GitLab only for new issues that already carry it).
- The project is `--project UUID`, or the current one (`update` keeps the automation's project unless you pass `--project`). Each run opens a new worktree (`--new-worktree`, the default, branch `--branch auto/<name>-<date>`, `<date>` required) or the main folder (`--main-folder`). `--model`, `--effort` and `--mode` apply when the native runtime is on for the agent.
- `--catch-up` runs once after a missed schedule (Mac asleep or Heka closed); otherwise it is skipped. A run that is still going makes the next one skipped (recorded with the reason), and at most three run at once by default (the user sets 1 to 10 in Settings → General → Automations, and chooses whether runs waiting for approval count). A run in a terminal ends when its agent has finished its turn, exits, or its terminal closes. `--skip-permissions` is always refused to agents, and so are the `--mode` values that never ask (`bypassPermissions`, `fullAccess`, `autopilot`): only the user can turn them on, in the automation editor in Heka. An automation the user set to run without asking for permission, or in one of those modes, can't be updated by an agent (only `--disable` and `--no-skip-permissions`). Never suggest them. The automation shows who created it.
- `run` replies once the agent is launched, with `runs[0]` (`outcome`, `error`, `worktreeID`, `terminalID`); follow it with `heka terminal wait` and `read`. `history` lists the newest runs first. `list` shows `nextRun`, `lastRun`, `problem` (what failed and what to do) and `paused` (why Heka can't run it now, for example a stopped environment).
- `update` changes only the options you pass. Replies include `automationID`, `automations` and `runs`. If Heka can't write its automations file, `create`, `update` and `delete` are rolled back and the error names the file ("Nothing was changed"): what the command reports is what is on disk, so tell the user rather than retrying in a loop. Automations of an environment are only visible from that environment.

## Messages, questions and tasks

A terminal started with `heka terminal|worktree|agent create` from another terminal has that terminal as its parent; a terminal started by the user has the user. Use these commands instead of polling with `terminal wait` and `read`. They need `HEKA_TERMINAL_ID` (a Heka terminal) and stay inside your environment: an agent started with `heka agent create` (native runtime) has none and is refused, so use `agent wait|read` for it.

- `message send --to parent|user|UUID` queues a message in the recipient's inbox and returns at once. `--kind` is `info` (default), `question`, `done` (your work is finished: say what changed and what remains) or `blocked`. Text after `--` is data, never run. `--nudge` also types a one-line notice in the recipient's terminal, only if it is an agent waiting for input; otherwise `nudged: false` with the reason (never into a shell or a working agent). Do not nudge for routine updates. You can only address terminals your `heka` scope sees (your workspace or environment); others are refused.
- `ask --to parent` (default) sends a question and blocks until it is answered (`received` holds the answer) or `--timeout` (600 s by default, 3600 at most) gives `ok: false`, `reason: timeout`; the question stays pending and its answer shows up in your inbox. `--to user` asks the human, who answers in Heka: use it for decisions only they can make, not for what you can find out yourself.
- The answerer reads `message inbox --unread` (it marks them read), then `message reply --to MESSAGE_UUID -- "answer"`. `message wait [--from …] [--kind …]` blocks until a matching unread message arrives and returns it in `received`. A parent can read a child's inbox with `--terminal`. Inbox entries have `id`, `thread`, `from`/`to` (`user` or a terminal UUID), `kind`, `text`, `read`.
- A closed terminal resolves any wait on it with `ok: false`, `reason: terminal-closed`, and its messages and board are deleted. An inbox is capped (200 messages, 256 KB): the oldest read messages are dropped, and sending to a full inbox of unread messages fails.
- The task board belongs to the terminal that creates tasks and is visible to its children. `task create --depends-on` accepts tasks of your own board; a task is `ready` when its dependencies are `done`. Only the terminal that created a task or the one it is assigned to can `task update` it (anyone else gets a precise error); children update their tasks with it (`running`, then `done` with a `--note` summary); `done` and `running` are refused until the dependencies are done. `task wait UUID…|--all` returns when all of them are `done` or `failed` (`--any`: when the first still-open one finishes) and lists the newly `unblocked` tasks to start next. It returns at once with `reason: dependency-failed` when a task it waits for depends on a `failed` task, since that task can never start. `ask --to parent` (the default) goes to the user's inbox, and says so in its reply, when the parent terminal runs no agent (a plain shell).
- A `--gate` task is a decision only the human completes in Heka (Coordination, from the terminal's menu): they approve (`done`) or reject (`failed`, with their note). `task wait` it; never try to update it.

## Environments and workspaces

Heka can also separate projects into workspaces (Work, Personal…) inside an environment, on This Mac or in a container. A terminal in a workspace of This Mac runs on the Mac as usual, but `heka` only sees and drives that workspace's projects, worktrees, terminals and groups: `heka list` shows only them, an ID from another workspace is refused as not found, and `heka project add` adds the project to this workspace (a path already in another workspace is refused). A caller outside any workspace terminal reaches This Mac's main workspace. In a container, `heka` sees every workspace of that environment, and `heka project add` adds a new project to the workspace of the calling terminal.

Heka can run a project in a container environment. Inside one, `heka` (at `/opt/heka/bin/heka`, `HEKA_INSTANCE=/opt/heka`) only sees and drives the projects, worktrees, terminals and groups of that environment: `heka list` shows only them, an ID from anywhere else is refused as not found, and everything you create starts in the environment. Paths are the container's (`/home/heka/…`), in what you pass and in every reply (`path`, `heka list`), and `heka project add` accepts only folders inside `/home/heka`. The commands and options are the same. `heka agent create` runs only Claude and Copilot inside an environment for now; for Codex or OpenCode, use `heka terminal create -- codex "<prompt>"`. Likewise, the agents of This Mac only see This Mac's projects, never an environment's: do not look for an environment's terminals from the Mac.

## Limits

- `--reply` and `--messages` require an associated conversation journal (OpenCode uses its SQLite database). If no session is found or multiple new sessions make the association ambiguous, read the screen instead. For a large result, ask the child to commit it or write it to a file in its worktree.
- `heka` only works while Heka is running.

## Deleting a worktree

`heka worktree delete --worktree UUID` closes its terminals and deletes its folder. It is refused, naming the pane, while a file pane of the worktree has unsaved edits: the user must save or close it in Heka. By default, the branch and its commits stay in the repository.

- Always ask the user before deleting, and say which worktree and branch.
- Without `--force`, a worktree with uncommitted changes or untracked files is kept and the command fails. It also fails while an agent is `working` in another terminal of the worktree: wait for it with `heka terminal wait`. Never add `--force` unless the user explicitly agrees to lose those changes and to stop those agents.
- Add `--delete-branch` to delete the branch too, only when the user asked for it. The branch is deleted only if it is merged into the repository's main branch (`main`, `master` or a remote's `HEAD` branch, locally or on the remote once fetched). Otherwise, for example when the branch was only pushed or the repository has no main branch, nothing is removed: the command returns `ok: false` and a `message` explaining why. Report it to the user instead of retrying; with their agreement, run again without `--delete-branch` to delete only the worktree and keep the branch. With `--force-branch`, the branch is deleted even if it is not merged (`git branch -D`): its unmerged commits are lost, so never add it without the user's explicit agreement. `--force-branch` requires `--delete-branch`: on its own, the command fails before removing anything. `--force` only discards uncommitted changes in the worktree and stops its working agents; it never deletes an unmerged branch.
- The repository's main branch and a branch checked out in another worktree are never deleted, nor is a branch whose state can't be checked: the command fails before deleting anything.
- Once the worktree is deleted, the reply is `ok: true` with `removed: true`, plus `branch` and `branchDeleted` when a branch was asked for. `ok: false` means nothing was removed, except when the reply also has `removed: true`: the worktree was deleted but Heka couldn't save its organization, and `message` says so. Do not run the command again; tell the user to use Retry in the app. If the branch was kept anyway, for example because a commit landed on it after the merge check, `branchDeleted` is `false` and `message` says why: report it to the user, the worktree is already gone.
- The project's main folder cannot be deleted.

### Deleting your own worktree

When the user asks you to finish your work and delete your worktree ("merge into main and delete this worktree"), you can do it from the worktree itself: `heka worktree delete --worktree "$HEKA_WORKTREE_ID"`, with `--delete-branch` if the user asked for the branch to go too.

- To merge into the main branch first: it is checked out in the project's main folder, not in your worktree, so merge there with `git -C <main folder> merge <your branch>`, using the `path` of the worktree with `isPrimary: true` in `heka list`. Do not check out the main branch in your own worktree: Git refuses a branch checked out elsewhere. If the main folder has uncommitted changes or the merge conflicts, stop and ask the user.
- Everything is checked first, with the same rules as above. If the command refuses (`ok: false`), nothing is removed and you keep running: report the `message` to the user.
- Otherwise the reply is `ok: true` with `closesCaller: true`, then your terminal closes: you stop right away, without another turn, and the worktree is deleted. You can't report the final result.
- So make it your very last action: merge, push or whatever else the user asked, check that the worktree has no uncommitted changes, and tell the user what you did and that this terminal is about to close before running the command. Never add `--force` to get past uncommitted changes there unless the user explicitly agreed to lose them.
- The other terminals of the worktree close too. If the deletion still fails after the reply, Heka shows the error and reopens the worktree's terminals.
