# Git Sync (optional)

Enable **Git Sync** in Tray > Modules. It is disabled by default and performs no network I/O or background work at startup. Nothing runs until you open the dialog, request repository status, or start a sync.

Install Git (`git.exe` on PATH). Install GitHub CLI (`gh.exe` on PATH) and authenticate with `gh auth login` once if you sync GitHub HTTPS remotes (`https://github.com/...`). Git Sync checks `gh auth status` only when the target remote uses GitHub HTTPS, and caches that result for the duration of a batch. SSH, local, and non-GitHub remotes do not require `gh`. Git commands run hidden through `Modules\GitSyncWorker.ps1`; no terminal window is shown.

## Entry points

- **Tray:** `Git Sync` submenu contains `Status...` (opens the status dialog), `Sync All Repositories` (no-dialog batch for every saved repository), and `Sync Repository...` (folder picker for one repository, no status dialog).
- **Action Palette:** `Git Sync: Status` opens the status dialog; `Git Sync: Sync Current Repository` syncs the active File Explorer repository; `Git Sync: Sync All Repositories` syncs all saved repositories without a dialog; `Git Sync: Sync Repository...` picks one repository folder and syncs it without a dialog.
- **Unified Assist Settings:** all four actions have optional shortcut fields with no default hotkey.
- **Explorer context menu:** `Git Sync...` appears for selected folders and the folder background after reinstalling the classic menu (Tray > Settings > Install Explorer commands...). Selected folders are synced directly as one single repo or one batch; the status dialog is not opened from Explorer. See [Explorer integration](EXPLORER-SHELL.md).
- **Status dialog:**

  - Shows repository name, branch, status, and path first, followed by compact row action icons at the end of each row (`↻` Fetch origin, `✓` Commit, `↓` Pull, `↑` Push).
  - The Status column summarizes each repository at a glance: dirty working trees (`Dirty (N changes) - sync blocked`), missing upstream (`No upstream`), clean branches up to date, branches that need a push (`Needs push (ahead N)`), branches that need a pull (`Needs pull (behind N)`), and diverged branches (`Diverged (ahead N, behind M)`). Dirty state is combined with the branch state when both apply.
  - Clicking `↻` fetches the tracking remote (or `origin`) with `--prune --tags` and refreshes status — safe even on dirty working trees.
  - Clicking `✓` opens the Commit dialog for that repository without changing the current multi-selection.
  - Clicking `↓` fetches and fast-forwards only (updating submodules if `HEAD` moved and `.gitmodules` exists), without pushing.
  - Clicking `↑` pushes ahead commits with `--no-follow-tags` without pulling or scanning submodules (or prompts `git push -u origin <branch>` if no upstream is set).
  - Clicking the branch name in the Branch column (shown with a `▾` hint) loads that repository's local branches and opens the Change Branch dialog. Double-clicking a branch cell does not open Explorer.
  - Right-clicking a row opens quick actions (`Fetch origin`, `Commit...`, `Commit & Push...`, `Pull`, `Push`, `Sync`, `Change branch...`, `Open folder`, `Copy path`, `Remove`). Double-clicking a row (other than the Fetch/Commit/Pull/Push/branch cells) opens the repository folder.
  - The dialog is resizable and closes with its title-bar X or `Esc`; failure prompts offer to highlight the log file directly in File Explorer.
  - `Add folder...` picks any folder and verifies that it is inside a Git repository.
  - `Remove selected` removes saved entries only; it never touches repository files or Git configuration.
  - `Refresh` re-checks local status and clears the cached branch list.
  - `Open logs` opens the Git Sync log folder.
  - The single sync button is dual-purpose: with rows selected it reads `Sync selected` and syncs those repositories as a single interactive sync (one selected) or as a batch (multiple selected); with no selection it reads `Sync all` and syncs every saved repository as a batch.
  - `Commit & Push...` opens the Commit & Push dialog for the selected repositories (one selected repository or several in sequence): it stages all changes including untracked files, commits on the current branch, and then pushes that branch without force. A commit-only action remains available from the row `✓` icon and the row context menu (`Commit...`).
  - The Branch column is the branch control: clicking a repository's branch name (or using `Change branch...` in the row context menu) loads that repository's local branches lazily (cached until manual `Refresh`) and switches the checked-out branch safely. It requires a clean working tree and refuses dirty/untracked trees without stashing or discarding anything.

Status checks are local-only and do not fetch. Status detects clean, dirty/untracked, detached HEAD, missing upstream, ahead, behind and diverged local tracking state.

## Changing branches

Sync always works on the branch currently checked out in Git. To sync a different branch, click the branch name in that repository's row (or right-click the row and choose `Change branch...`) and pick a branch from the Change Branch dialog:

- Clicking the branch cell loads that repository's local branches on demand through the hidden worker; if the list is not cached yet, the dialog opens as soon as the list arrives.
- Lists local branches (`refs/heads`) through the hidden worker. The current branch is preselected.
- Blocks missing branches, branch names starting with `-`, dirty/untracked working trees, and non-repository folders.
- Uses `git switch --no-guess <branch>` only after confirming the tree is clean. It never force-switches, stashes, resets, merges or discards changes.
- Works from a clean detached HEAD by switching to the selected local branch.
- Records the switch in a Git Sync log and refreshes the repository status afterward.

For no-dialog syncs, make sure the repository is already on the desired branch in Git; `Git Sync: Sync All Repositories` and `Sync Repository...` use the checked-out branch of each repository.

## Committing and pushing changes

There are two explicit commit flows in the status dialog; both ask for a commit message first and reject empty messages before anything is staged:

- **Commit only:** click the `✓` Commit icon on a row or choose `Commit...` in the row context menu. It stages and commits locally and never pushes.
- **Commit & Push:** select one or more saved repositories and click `Commit & Push...` in the footer, or choose `Commit & Push...` in a row's context menu. It stages, commits, then pushes in one flow.

For each repository the hidden worker:

- Verifies the folder is a Git repository and reads the current branch with `git status --porcelain=v2 --branch --untracked-files=normal`.
- Blocks detached HEAD, unborn branches, unmerged paths, and in-progress merge/cherry-pick/revert/rebase/bisect operations before staging or committing.
- Reports `nothing_to_commit` as skipped when the working tree has no changes. For Commit & Push, a clean tree still checks the push so previously committed local work can be pushed.
- Stages all changes including untracked files (`git add -A`) and commits them on the current branch (`git commit -m "<message>"`).
- For Commit & Push only, pushes the current branch using the same safe push rules as the Push action: an explicit branch refspec, no tag following, and no force flags. If the branch has no upstream, the usual prompt offers `git push -u origin <branch>`; the push runs only after that approval. If the push is declined or fails, the local commit is kept and the result reports it as committed locally.
- Records the commands and results in the Git Sync log and reports the new short commit hash and branch.
- Never amends, rewrites history, or changes branches. Commit only does not push.

When several repositories are selected, Commit & Push processes them sequentially in one hidden worker with the same commit message for each. Manual commits are explicit user actions only. Nothing in automated status checks or syncs commits, stashes, resets, or discards changes.

## Interactive sync behavior

For each repository, the worker runs these steps in order:

1. Verifies `git.exe` and resolves the repository root from the selected folder.
2. Reads the current branch, tracking state, and working tree cleanliness in one `git status --porcelain=v2 --branch --untracked-files=normal` pass. Detached HEAD, unborn branches, and any modified/staged/deleted/untracked files block sync; nothing is committed, stashed or discarded.
3. Checks the current branch upstream:
   - **No upstream (single sync):** if an `origin` remote exists, the dialog asks before running `git push -u origin <branch>`. Declining skips the repository. If `origin` is missing, sync fails with `missing_origin`.
   - **No upstream (batch):** the repository is skipped and reported; batch sync never prompts for a new upstream branch. Add/configure the upstream manually or sync that repository individually.
   - **Existing upstream:** verifies both remote and merge branch config are set and continues with that tracking remote.
4. Only when the target remote (upstream remote, or `origin` for a new upstream) has a GitHub HTTPS fetch or push URL (`https://github.com/...`): verifies `gh.exe` and `gh auth status` (cached across a batch), then checks whether GitHub CLI is configured as the Git credential helper for `github.com`. If missing, the dialog asks before running `gh auth setup-git`. Declining leaves Git configuration unchanged and fails that repository. Approving updates Git configuration globally for GitHub hosts and uses the existing `gh` login.
   - Unrelated remotes on the same repository are not scanned or fetched.
   - SSH remotes use your existing SSH agent/keys.
   - Other remotes use your existing Git credential configuration.
   - Credential and terminal prompts are disabled for the hidden worker, so authentication must already be usable non-interactively. If not, sync fails with the command output in the log.
5. Fetches the target remote, prunes its deleted remote-tracking refs, and fetches tags:

   ```
   git fetch --prune --tags <remote>
   ```

6. For an existing upstream, fast-forwards the current branch only:

   ```
   git -c pull.rebase=false -c rebase.autoStash=false -c merge.autoStash=false pull --no-rebase --ff-only --no-autostash
   ```

   If the branch diverged or the pull fails, sync stops and reports `diverged`. It never continues with a merge commit, rebase, reset, stash or force-push. Local and remote commits remain untouched; resolve divergence manually.
7. Only when the pull actually moved `HEAD` **and** a `.gitmodules` file exists, updates submodules recursively:

   ```
   git submodule update --init --recursive
   ```

8. Pushes the current branch when local commits are ahead of its upstream. The push uses an explicit branch refspec, disables tag following and never force-pushes:

   ```
   git -c push.followTags=false push --no-follow-tags <remote> HEAD:<upstream-merge-ref>
   ```

   Normal interactive sync may push automatically after a fast-forward pull without another confirmation. Local tags are never pushed automatically; tags are only fetched.

For a confirmed new branch (`git push -u origin <branch>`):

- If `origin/<branch>` does not exist yet, the worker creates it with `git push --no-follow-tags -u origin <branch>`.
- If `origin/<branch>` already exists after fetch, the worker first tries the same fast-forward-only pull for that branch and updates submodules, then sets tracking with `push --no-follow-tags -u origin <branch>`. If that branch diverged, sync stops without pushing or setting upstream.

## Batch sync

The dual-purpose Sync button (`Sync all` with no selection, `Sync selected` with a selection that has more than one repository), multi-selection `Commit & Push...`, and Explorer multi-folder Git Sync run repositories sequentially inside a single hidden worker process (`sync_batch`), streaming per-repository progress to the dialog while caching `gh auth status` across the batch. If a repository needs `gh auth setup-git` consent, the batch pauses to prompt once and resumes the remaining repositories in a single worker. A failure or skip is recorded and the batch continues with the next repository. At the end, the dialog/Explorer batch shows a summary dialog listing each repository's result (limited to the first 25 lines; the full command log is on disk) and the log location. One sync job runs at a time across Unified Assist; status checks use a separate worker slot and run in parallel (up to 6 repositories concurrently) using single-call `git status --porcelain=v2 --branch`.

### No-dialog sync

`Git Sync: Sync All Repositories` and `Git Sync: Sync Repository...` (Tray > Git Sync or Action Palette) start the same batch pipeline without opening the status dialog. The repository picker selects one repository; use saved repositories with `Sync All Repositories`, Explorer multi-selection, or the status dialog to sync several repositories at once. No-dialog batches use the same current-branch-only and safety rules as other batches: repositories without an upstream are skipped and reported instead of prompting to create one.

When a no-dialog batch finishes:

- A tray notification reports the concise synced/skipped/failed counts and the log path.
- Full details are written to the existing batch log.
- A details prompt opens only when at least one repository failed; successful and skipped-only runs stay quiet apart from the tray notification.
- The first GitHub HTTPS credential-helper consent prompt still appears if `gh auth setup-git` approval is needed, because that changes Git configuration.

If a sync job is already running, the new action reports that it is busy instead of starting a second worker. If no repositories are saved, `Sync All Repositories` notifies you instead of opening the dialog.

If credential helper setup is declined during a batch, the batch does not ask again for later repositories; their GitHub HTTPS syncs fail with the declined-credential result. If approved and setup succeeds, later repositories see the configured helper.

## Safety rules

Git Sync never:

- force-pushes (`--force`, `--force-with-lease`, `-f`);
- hard-resets, rebases, auto-merges or deletes branches;
- auto-commits, auto-stashes or discards changes (only the explicit `Commit...` and `Commit & Push...` actions commit, and only after you enter a message and confirm);
- pushes local tags automatically;
- modifies files or Git configuration just by checking status;
- runs a hidden interactive terminal or credential prompt.

A diverged repository or dirty working tree stops sync/fetch/pull/push with an explanation (explicit `Commit` / `Commit & Push` stage the changes first), and the command log records Git commands, output, exit codes and results.

## Files and settings

- Saved repositories configuration: `Documents\UnifiedAssist\GitSync.ini` under the existing `[Favorites]` section as numbered paths (`1=...`, `2=...`). Duplicate paths are ignored case-insensitively and gaps in numeric keys are handled safely.
- Logs: `Documents\UnifiedAssist\GitSync\Logs\sync-YYYYMMDD-HHMMSS-####.log`. Logs are append-only and include the start header, Git/GitHub CLI commands with output/exit codes, and the final result/summary. Old `sync-*.log` files are pruned automatically (keeping up to 100 logs within 30 days). The worker writes its JSON result atomically; temporary request/result/progress files in the temp folder are removed by the module after each job.
- `Sync Current Repository` only uses an explicit source window or the active File Explorer window (never falling back to an unrelated background Explorer window).
- Repository join index: `Documents\UnifiedAssist\GitSync\repo-index.json`, written after every status refresh. Each GitHub repository is keyed by its lower-cased `owner/repo` (derived from `remote.*.url`, preferring `origin`) with `path`, `branch`, `ahead`, `behind`, `dirty` and `checked`. Entries are only added or replaced, never removed, so a repository that was removed from the saved list keeps its last-known mapping until it is refreshed again.
- The Issue Browser reads this index instead of running Git: it shows a **Local** column (`branch`, `N↑`/`N↓`, `*` when dirty) and offers **Sync this repo** and **Open folder** in the row menu when the issue's repository has a local working copy. Nothing is fetched here, so the state can be stale until the next Git Sync status refresh, and Git Sync must be enabled for the sync action.
- Module switch and shortcut state use the existing `Documents\UnifiedAssist\Modules.ini` (Git Sync defaults to disabled) and Unified Assist Settings.

## Limitations

- Only the current checked-out branch is synced; other branches are fetched as remote-tracking refs only. Use the Branch column picker in the status dialog before syncing a different local branch.
- Divergence and conflicts are reported, not resolved. There is no automatic merge, rebase or conflict editor.
- New-upstream setup only targets the remote named `origin`.
- Submodules are updated only after a pull that moves `HEAD` when `.gitmodules` is present; already-up-to-date repos are not scanned for submodules.
- Authentication must work non-interactively in the hidden worker (SSH agent, existing credential helper/manager, or approved `gh` helper). Run Git manually once if you need an interactive login or host-key confirmation.
- Explorer context-menu registrations already installed on a machine are not updated automatically; reinstall the Explorer menu to see the new folder/background Git Sync commands.
- Automated tests use temporary local repositories and a mock `gh.exe`. Smoke-test against your real remote types (GitHub HTTPS with `gh`, SSH, other HTTPS) on Windows before relying on it for important repositories.
- `Commit...` and `Commit & Push...` always stage all changes (including untracked files) and use one message for every selected repository. There is no partial staging or amend UI. `Commit & Push...` does not fetch or pull before pushing, so a remote that moved ahead rejects the push after the local commit is created; the local commit remains and you can run Sync and Push afterward.

## Tests

`1- Running\Tests\GitSync.Tests.ps1` exercises the PowerShell worker with real temporary Git repositories and bare remotes (status states, branch listing/switching, manual commit staging/blocking without push, commit & push success/no-op/missing-upstream retry/batch/push-failure behavior, dirty/detached/missing upstream/missing origin blocks, `gh` auth and credential-helper consent/failure, fetch/prune/tags, fast-forward pull, recursive submodule update, ahead push without tags or force, new-upstream push `-u`, new-upstream existing-remote fast-forward, diverged stops) and runs an AutoHotkey harness for favorites INI handling, status/result/commit formatting, batch continuation bookkeeping, shortcut/action registration, worker command mapping and disabled-module behavior.

Run (AutoHotkey v2 path is auto-detected from the standard Program Files/LocalAppData locations, or pass `-AhkPath`):

```powershell
powershell -NoProfile -File "1- Running\Tests\GitSync.Tests.ps1"
# or
& ".\1- Running\Tests\GitSync.Tests.ps1" -AhkPath "C:\Users\<you>\AppData\Local\Programs\AutoHotkey\v2\AutoHotkey64.exe"
```
