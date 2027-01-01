# dodi-dev

DodiHome's development workflow for Claude Code, Codex and Grok Build. You approve the scope and you merge the pull requests. Everything between runs on its own.

| Skill | Use it to |
| --- | --- |
| `brainstorm` | Turn a theme into an approved epic or program |
| `assess` | Split an epic or program into tickets |
| `program` | Run a program of several epics |
| `drive` | Run one epic to an open pull request |
| `mature` | Take a ticket to a reviewed plan |
| `deliver` | Take a planned ticket to landed code |
| `review` | Review a plan or a change |
| `file-ticket` | File one small ticket |
| `plugin-release` | Release this plugin, when a person asks |

`drive` starts `mature` and `deliver` for you, each ticket in its own session.

## Two machines on one epic

An epic goes through three stages, and each can run on a different machine. Intake is `brainstorm`: it ends with the epic filed and its scope approved by you, and nothing matures before that. It pushes nothing and holds no seat.

After intake an epic has two seats. Ask `drive` for maturing only on one machine and delivery only on another, and both run at once; ask for neither and one machine does both.

| Seat | Does | Needs |
| --- | --- | --- |
| Maturing | Splits the epic, writes and reviews plans, and brings you every question, including those delivery lanes raise | Linear, and a clone it can read. It pushes nothing |
| Delivery | Codes, reviews and lands every ticket that has an approved plan, then opens the epic's pull request | Linear, and push access |

The line between them is a ticket's approved plan. A driver gives up its seat when it is done; a machine that disappears loses it after an hour. When maturing has finished and a delivery lane raises a question, start a maturing driver again to answer it.

## What a machine needs

- `git`, `gh` signed in, Python 3.9 or later, and the `claude` CLI. Reviews also need `codex` or `grok`, since the writer's vendor never reviews its own work.
- A Linear key: `LINEAR_API_KEY`, or `LINEAR_DODI_API_KEY` in `~/.linear.env`.
- In each product repository, a `.dodi-dev.json`:

  ```json
  {"ci": "scripts/short-check.sh --base {base}", "merge_into": "integration", "full_run": "full-run"}
  ```

  | Key | Meaning | Read from |
  | --- | --- | --- |
  | `ci` | The short check a lane runs before it lands, and `epic.py pr` runs on the epic before it opens its pull request. `{base}` becomes the branch to compare with. The full test set is GitHub's | The ticket's worktree, or the synced epic |
  | `merge_into` | Optional. The branch pull requests go to. It must exist on origin. Without it, the default branch. The repository must post the commit status `Quick check (<merge_into>)` on pull requests into that branch (`Quick check (integration)`, say): `epic.py checks` reads only that there, and every check anywhere else | origin's default branch |
  | `full_run` | Optional, with `merge_into`. The one check or commit status that carries the full run's verdict on that branch. `epic.py target` reads it. The pull request for a red full run's repair gets the label `integration-fix`, which the repository's hold must let through | origin's default branch |

  Epics start from the default branch, sync with the `merge_into` branch before every delivery lane starts and again just before their pull request, and are finished when you merge them into it. A ticket with no epic starts from it and goes to it. A pull request that is already open keeps its own target.

## Folders

The main checkout stays on the default branch. Every other branch gets its own worktree beside it, named after its ticket:

| Folder | Holds |
| --- | --- |
| `../<repo>-epic-DOD-1` | The epic's branch, updated as each ticket lands. `epic.py close` removes it |
| `../<repo>-DOD-2` | A ticket being delivered |
| `../<repo>-mature-DOD-2` | A ticket being matured |
| `../<repo>-check-DOD-1` | The synced epic while `epic.py pr` checks it. Removed once the result is read |

A folder with uncommitted changes, or commits that are not on origin, is never updated or removed.

## Settings

| Setting | Meaning |
| --- | --- |
| `config/workflow.json` | Models by complexity, review rounds, and when a machine is too busy for another lane |
| `DODI_LANE_PERMISSION_MODE` | Claude's permission mode for lanes. Default `auto` |
| `DODI_DEV_HOME` | Logs and running state. Default `~/.dodi-dev` |
| `DODI_TEAM` | Linear team key used to read a program and to file a repair that belongs to no epic. Default `DOD` |
| `KPR_GATE2_REPOS` | Repositories where agents cannot merge a pull request into `main`, `master` or the `merge_into` branch. Default `dodi_v2` |

`tail -f` a lane's log to watch it: `lane.py list` prints the path.
