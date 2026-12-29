# Performance checks

After reloading Unified Assist, open **Diagnostics** and choose **Copy performance**.
Save the first report before resetting counters. Startup measurements run once
and begin after AutoHotkey has parsed the script. Each startup row measures the
elapsed time since the preceding checkpoint, including any intervening work.

For a repeatable comparison, use the same settings, foreground window, and
watched folders. Take an idle sample for one minute, then reset counters and
repeat the same shortcuts and menu searches. Compare call counts, averages
and maxima. A handler can include time spent waiting for a dialog or menu
selection. Use the preparation and menu build rows to isolate work before
interaction. Pie menu construction occurs when opening the launcher.

## Folder monitoring

The Floater takes an immediate baseline and scans again on the first timer
tick. On fixed local drives, a Windows change notification lets later idle
ticks skip enumeration. Pending writes, queued batches, previous errors,
manual checks and a 30-second reconciliation interval still trigger scans.
Unsupported paths use polling. The skipped row counts avoided snapshots.
Disabling the watcher releases its notification handles.

## Focused tests

Run from the repository root with AutoHotkey v2 installed.

```powershell
./tests/Run-AhkTest.ps1 Syntax
./tests/Run-AhkTest.ps1 Performance
```

The performance test needs a local fixed-drive temporary directory. It checks
recursive notifications, rearming, fallback polling, independent automation
baselines, inactive corners and built-in action labels. The timings compare
individual operations within one process. They exclude dynamic actions from
the catalog rebuild and use freshly created files for the snapshot sample.
Treat them as diagnostic measurements, not thresholds for the whole app.
