# Process Cleanup

Open **Running Programs → Process Cleanup** or **Tray → Settings → Process Cleanup**. You can also search the Action Palette or assign a shortcut in Unified Assist Settings. All entry points open the review panel. No shortcut runs a cleanup directly.

## First run

1. Look through the available items at the top. The remaining rows include protected apps, stopped services and items absent from this PC. Nothing starts checked.
2. Check only features you can do without for this session. For example, on a PC without a fax or media sharing, review **Fax** and **Media library sharing** first. A stopped service already uses no running service instance, so selecting it will have no effect this time.
3. To reuse your choices, type a name such as **Focus** and choose **Save profile**. Choose an existing name to restore its checks. Change the name to save a separate copy.
4. Finish downloads, updates and sync, and save open work. Choose **Review and run once** to refresh the scan. Read the actions and skips before confirming. Choose **Cancel** to make no changes.
5. Check the results. To repeat, review and confirm again. Windows and applications can restart items at any time. There is no watcher, scheduled cleanup or startup change.

**Quick select** replaces the current checks without changing your saved profile. **All** includes the full catalog, including items absent from this PC. **None** clears the checks. **Must review**, **Normal** and **Think** select one level. **Updates** selects only the app update helpers in Normal. Wait for installations to finish before stopping any updater.

## Understanding the suggestions

| Review level | Meaning | Examples |
| --- | --- | --- |
| Must review | Look at these first if you never use the feature. No stop is mandatory. | Retail Demo, Fax, downloaded maps |
| Normal | A feature may stop or an update may be delayed. | Phone Link, Xbox accessories, app update helpers |
| Think | Check for active work, calls or downloads before selecting. | Browsers, sync clients, print spooler |

The catalog is shared across PCs. The levels are Unified Assist recommendations. The feature descriptions draw on [Microsoft's service guidance for Windows IoT Enterprise](https://learn.microsoft.com/en-us/windows/iot/iot-enterprise/optimize/services). Desktop users should decide based on their own workload.

## What a run changes

- **Apps** are grouped by executable name. Any visible window, including a minimized window, blocks its group. Checks include the Windows account, session, elevation, critical status and managed pause state. The panel compares process IDs, creation times and executable paths before ending reviewed instances. Ending a background app is forceful and can lose unsaved data. Open the app normally to use it again.
- **Services** get a single Windows stop request by exact service name. Windows can refuse a stop, including when running services depend on it. There is no forced dependency stop or termination of shared service hosts. Administrator approval may appear separately for each service. Use Windows Services to start an item again if needed. [Microsoft documents the service stop behavior here.](https://learn.microsoft.com/en-us/windows/win32/services/stopping-a-service)
- **Memory** shows private MiB when all members of an app group can be measured. Shared service memory is omitted. The number is not a prediction of reclaimed RAM.
- **Profiles** are saved in `Documents\UnifiedAssist\ProcessCleanup.json` for the current user. The file stores names and known catalog IDs only. A profile can include items absent from this PC. Unknown IDs and commands are rejected. Deleting a profile removes its choices without changing running programs.

## Validation

Run `./tests/Run-AhkTest.ps1 ProcessCleanup` on Windows. The suite checks temporary profile storage, live discovery, eligibility, changed identities and both responses to a simulated confirmation. It never calls the execution methods.
