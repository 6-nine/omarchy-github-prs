# GitHub Pull Requests for Omarchy

A bar widget that counts the open pull requests on one GitHub repository and
opens a panel where you can see their checks, reviews and mergeability, and
merge them without opening a browser.

![GitHub Pull Requests panel](preview.png)

## Screenshots

| Open pull requests | Merge options |
| --- | --- |
| ![Open pull requests with their check status, author, age and lines changed](screenshots/1-pull-requests.png) | ![An expanded pull request with branches, status, merge method and delete-branch toggle](screenshots/2-merge-options.png) |
| **Confirm the merge** | **Switch repository** |
| ![The merge button asking for a second press to confirm](screenshots/3-confirm-merge.png) | ![The searchable repository picker](screenshots/4-switch-repository.png) |

## Features

- **Open PR count** in the bar for the repository you pick.
- **One repository at a time.** Pick it once from a searchable list of your
  repositories. It is saved and stays until you switch.
- **Status at a glance:** ready, checks running, checks failing, conflicts,
  changes requested, blocked by branch rules, behind, or draft, in your
  theme's own colors.
- **Details per PR:** head and base branch, checks passed, review decision,
  files changed, and lines added and removed.
- **Merge from the panel** as a merge commit, squash or rebase. Only the
  methods the repository allows are offered, and *Merge commit* is the
  default. Merging needs a second press to confirm. You can optionally delete
  the branch afterwards. If GitHub refuses a merge, its reason is shown.
- A desktop notification when a merge lands.
- Works entirely from the keyboard and follows the Omarchy theme.

## Dependencies

- [GitHub CLI](https://cli.github.com/) (`gh`), signed in:

  ```bash
  omarchy pkg add github-cli
  gh auth login
  ```

  The widget uses the account `gh` is signed in as and never stores a token
  of its own. To merge, that account needs write access to the repository.

## Install

```bash
omarchy plugin add https://github.com/6-nine/omarchy-github-prs.git --enable
```

Or place it on the bar yourself:

```bash
omarchy bar put io.github.6-nine.github-prs --section right
```

## Usage

| Mouse | Action |
| --- | --- |
| Left click | Open the panel |
| Right click | Refresh |
| Middle click | Open the repository's pull requests on github.com |

| Key | Action |
| --- | --- |
| ↑ ↓ / j k | Move between pull requests |
| Enter / Space | Show or hide details |
| ← → | Change merge method |
| `m` | Merge (press again to confirm) |
| `o` | Open the pull request on GitHub |
| `d` | Toggle "delete branch after merge" |
| `r` | Refresh |
| `s` or `/` | Switch repository |
| Esc | Collapse, go back, or close |

The first time the panel opens, it asks you to choose a repository.

## Configure

Settings live in the widget's entry in `~/.config/omarchy/shell.json`:

| Key | Default | Meaning |
| --- | --- | --- |
| `repo` | `""` | `owner/name`, normally set from the panel |
| `mergeMethod` | `"merge"` | `merge`, `squash` or `rebase`, preselected when you open a PR |
| `deleteBranch` | `false` | Delete the head branch after merging |
| `refreshIntervalSec` | `180` | How often the bar count refreshes while the panel is closed. `0` turns it off |

## Network and safety

All traffic goes through `gh` to GitHub:

- open pull requests are listed when the panel opens, every 45 seconds while
  it is open, and every `refreshIntervalSec` while it is closed
- your repositories are listed only while the repository picker is open
- a merge runs only after you confirm it, and only for the head commit that
  was on screen when you did: it is sent with `--match-head-commit`, so if
  new commits land on the branch in between, GitHub refuses the merge and
  nothing is merged

Every `gh` request has a deadline (20 to 90 seconds depending on the
request) and a cap on how much output it may return. When either is passed,
the request ends there and is reported, whatever the `gh` process does: it is
sent SIGTERM, then SIGKILL if it is still running two seconds later. If `gh`
can't be started at all, that is reported too. Nothing leaves the panel busy
or fills the shell's memory.

Every command is an argument list built from validated values (repository
`owner/name`, PR number, merge method). Nothing passes through a shell. Text
from GitHub is shown as plain text only. No elevated privileges are used, and
the widget writes nothing outside its own `shell.json` entry.

## IPC

```bash
omarchy-shell io.github.6-nine.github-prs toggle|open|close|refresh|count|repository
omarchy-shell io.github.6-nine.github-prs setRepository owner/name
```

## Remove

```bash
omarchy plugin remove io.github.6-nine.github-prs
```

## Tests

```bash
node tests/model.test.js
tests/gh-process.sh   # needs quickshell; runs offscreen
```

## License

MIT
