[← Back to README](../README.md) · [Installation](installation.md) · **Usage & Options** · [Notifications](notifications.md) · [Advanced Features](advanced-features.md) · [Troubleshooting](troubleshooting.md)

# Usage & Configuration Options

This page explains how the script executes, lists all supported command-line arguments, and documents core SnapRAID and reporting options from `script-config.conf`.

---

## How It Works

The script runs a structured pipeline on every invocation:

```mermaid
flowchart TD
    A["Preprocessing: config, dependencies, parity/content files, prior sync check"] --> B{"--dry-run?"}
    B -- Yes --> C["Run snapraid diff & evaluate thresholds, then exit"]
    B -- No --> D["Optional: Pause/Stop Docker & run Before Hook"]
    D --> E["Run snapraid touch & snapraid diff"]
    E --> F{"Parity out of sync?"}
    F -- No --> I{"Scrub due?"}
    F -- Yes --> G{"Thresholds exceeded?"}
    G -- "No (or forced / ADD_DEL ratio met / warn limit reached)" --> H["Run snapraid sync"]
    G -- Yes --> J["Skip sync & scrub; report WARNING"]
    H --> I
    I -- Yes --> K["Run snapraid scrub"]
    I -- No --> L["Postprocessing"]
    K --> L
    L --> M["SMART log, array status, restore Docker, After Hook, Spindown"]
    M --> N["Send email & 3rd-party notifications"]
```

### Step-by-Step Summary

1. **Preprocessing:** Validates `CONFIG_VERSION`, checks dependencies, verifies that all parity and content files exist, and confirms the previous sync completed cleanly.
2. **Container & Hook Prep:** Optionally pauses/stops configured [Docker containers](advanced-features.md#docker-container-management) and runs your `BEFORE_HOOK_CMD`.
3. **Touch & Diff:** Runs `snapraid touch` (fixes zero sub-second timestamps) followed by `snapraid diff` to count added, deleted, moved, copied, and updated files.
4. **Threshold Evaluation & Sync:**
   - If deleted or updated counts stay within `DEL_THRESHOLD` and `UP_THRESHOLD`, `snapraid sync` runs automatically.
   - If thresholds are exceeded, `sync` is skipped unless:
     - `--force-sync` is passed (or `SYNC_WARN_THRESHOLD=0`),
     - Consecutive warnings reach `SYNC_WARN_THRESHOLD`, or
     - `ADD_DEL_THRESHOLD` is set and the added-to-deleted file ratio exceeds it.
5. **Scrub:** If the array is in sync (either no changes or after a successful `sync`), runs `snapraid scrub` on a configurable percentage and age of blocks. If `sync` was skipped or failed, `scrub` is skipped.
6. **Postprocessing & Reporting:** Collects optional `snapraid smart` and `snapraid status` output, restores Docker containers, runs `AFTER_HOOK_CMD` / `hd-idle` spindown, and sends your email report and [3rd-party notifications](notifications.md).

---

## Command-Line Arguments

Command-line arguments override the defaults in `script-config.conf` for a single run:

| Argument | Description |
| :--- | :--- |
| `--config <path>` | Specifies an alternative configuration file path (e.g., `/home/alternate_config.conf`). |
| `--force-sync` | Forces a `SYNC` job by ignoring `DEL_THRESHOLD` and `UP_THRESHOLD`. |
| `--force-zero` | Forces syncing files that shrank to zero bytes (overrides `FORCE_ZERO` in config). **Use with caution.** |
| `--bypass-sync-error` | Allows the script to proceed even if the previous SnapRAID sync did not complete cleanly. **Use with caution.** |
| `--dry-run` | Runs pre-flight checks and `snapraid diff` with threshold evaluation, then exits without running `SYNC`, `SCRUB`, spindown, or sending notifications. |
| `--help` | Displays usage summary and exits. |

---

## Core Configuration Options

All options below are configured in `script-config.conf`. If you are unsure what to change, the default values are sensible for most setups.

### Sync & Thresholds

| Option | Default | Description |
| :--- | :--- | :--- |
| `DEL_THRESHOLD` | `500` | Maximum number of deleted files allowed before blocking `sync`. |
| `UP_THRESHOLD` | `500` | Maximum number of updated files allowed before blocking `sync`. |
| `ADD_DEL_THRESHOLD` | `0` | Allows `sync` even if `DEL_THRESHOLD` is breached when `added / deleted > ADD_DEL_THRESHOLD` (e.g., `0.76` for 3800 added / 5000 deleted). Set `0` to disable. |
| `SYNC_WARN_THRESHOLD` | `-1` | Number of consecutive threshold warnings before forcing a `sync`. `-1` never forces `sync` (default); `0` always forces `sync`. |
| `IGNORE_PATTERN` | `()` | Bash glob patterns excluded from `diff` threshold counts (e.g., `("*.tmp" "/var/cache/*" "*/backup/*")`). |

> [!WARNING]
> **Using `IGNORE_PATTERN`:** This is an advanced feature using Bash pathname expansion. Never use it to ignore frequently changing files that you expect to recover—that will leave parity out of sync for those files. Use SnapRAID's native `exclude` rules in `snapraid.conf` instead ([SnapRAID Manual §7.7](https://www.snapraid.it/manual#7.7), [§8](https://www.snapraid.it/manual#8)).

### Scrub

| Option | Default | Description |
| :--- | :--- | :--- |
| `SCRUB_PERCENT` | `5` | Percentage of array blocks to scrub per run (`0` disables scrub; `100` scrubs the entire array). |
| `SCRUB_AGE` | `10` | Minimum age in days before a block is eligible to be scrubbed again. |
| `SCRUB_NEW` | `0` | Set to `1` to scrub newly synced blocks immediately. |
| `SCRUB_DELAYED_RUN` | `0` | Run scrub only once every *N* script executions (e.g., `7`). `0` scrubs on every eligible run. |

### Integrity & Safety

| Option | Default | Description |
| :--- | :--- | :--- |
| `PREHASH` | `1` | Reads data twice before syncing to mitigate lack of ECC memory and verify moved files. Set `0` to disable. |
| `FORCE_ZERO` | `0` | Allows syncing files that became zero bytes in size. Disabled by default; **use with caution**. |
| `SNAPRAID_CONF` | `"/etc/snapraid.conf"` | Path to your SnapRAID config file (auto-detected on OMV7+ if a single file exists in `/etc/snapraid/`). |

### Reporting, Logs & Updates

| Option | Default | Description |
| :--- | :--- | :--- |
| `VERBOSITY` | `0` | Set to `1` to include full `TOUCH` and `DIFF` output in emails (produces very large emails; not recommended). |
| `RETENTION_DAYS` | `0` | Days to retain detailed logs in `SNAPRAID_LOG_DIR`. `0` overwrites `/tmp/snapRAID.out` on each run. |
| `SNAPRAID_LOG_DIR` | `"$HOME"` | Directory where timestamped logs are saved when `RETENTION_DAYS > 0`. |
| `SMART_LOG` | `1` | Includes `snapraid smart` disk health report in the email output. |
| `SNAP_STATUS` | `0` | Set to `1` to include `snapraid status` array summary in the output. |
| `CHECK_UPDATES` | `1` | Checks GitHub for newer script releases and alerts via configured notification channels. |

Advanced system paths (`SNAPRAID_BIN`, `MAIL_BIN`, `TMP_OUTPUT`, `SNAPRAID_LOG`) are under `SYSTEM CONFIGURATION` at the bottom of `script-config.conf`—only change them if your distribution places binaries elsewhere.

---

## Example Email Report

By default (`VERBOSITY=0`), the script strips verbose file lists from `TOUCH` and `DIFF` so the email remains concise and readable. The full output is still written to `/tmp/snapRAID.out` (or retained in `SNAPRAID_LOG_DIR` if `RETENTION_DAYS > 0`).

<details>
<summary>Click to expand a sample email report</summary>

```markdown
[COMPLETED] DIFF + SYNC + SCRUB Jobs (SnapRAID on omv-test)

SnapRAID Script Job started [Sun Jan 4 12:58:25 CET 2026]
Running SnapRAID version 12.3
SnapRAID AIO Script version 3.4
Using configuration file: /usr/sbin/snapraid/script-config.conf
Preprocessing

Apprise service notification is enabled.
SnapRAID is not running, proceeding.
SnapRAID output retention is enabled. Detailed logs will be kept in /root for 3 days.
Proceeding with the omv-snapraid-.conf file: /etc/snapraid/omv-snapraid-0859ab15-e1d1-4574-9f5d-cf65f63c962d.conf
Checking if all parity and content files are present.
All parity files found.
All content files found.
Previous sync completed successfully, proceeding.
Processing
SnapRAID TOUCH [Sun Jan 4 12:58:25 CET 2026]

Checking for zero sub-second files.
No zero sub-second timestamp files found.
TOUCH finished [Sun Jan 4 12:58:25 CET 2026]
SnapRAID DIFF [Sun Jan 4 12:58:25 CET 2026]

DIFF finished [Sun Jan 4 12:58:25 CET 2026]
SUMMARY: Equal [2641] - Added [1] - Deleted [1] - Moved [0] - Copied [0] - Updated [0]
There are deleted files. The number of deleted files (1) is below the threshold of (2).
There are no updated files, that's fine.
SYNC is authorized. [Sun Jan 4 12:58:25 CET 2026]
SnapRAID SYNC [Sun Jan 4 12:58:25 CET 2026]

Self test...
Loading state from /srv/dev-disk-by-uuid-1b5e3b98-4dd5-4690-9f40-a9570d4b379f/snapraid.content...
Scanning...
Scanned DATA in 0 seconds
Using 1 MiB of memory for the file-system.
Initializing...
Hashing...
SYNC - Everything OK
Resizing...
Saving state to /srv/dev-disk-by-uuid-1b5e3b98-4dd5-4690-9f40-a9570d4b379f/snapraid.content...
Saving state to /srv/dev-disk-by-uuid-3b2a06c9-5f46-4648-9d45-135e393c6efe/snapraid.content...
Verifying...
Verified /srv/dev-disk-by-uuid-1b5e3b98-4dd5-4690-9f40-a9570d4b379f/snapraid.content in 0 seconds
Verified /srv/dev-disk-by-uuid-3b2a06c9-5f46-4648-9d45-135e393c6efe/snapraid.content in 0 seconds
Using 32 MiB of memory for 64 cached blocks.
Selecting...
Syncing...
   DATA 47% | *****************************
 parity  0% |
   raid  1% |
   hash  3% | **
  sched 45% | ***************************
   misc  2% | *
            |______________________________________________________________
                           wait time (total, less is better)
SYNC - Everything OK
Saving state to /srv/dev-disk-by-uuid-1b5e3b98-4dd5-4690-9f40-a9570d4b379f/snapraid.content...
Saving state to /srv/dev-disk-by-uuid-3b2a06c9-5f46-4648-9d45-135e393c6efe/snapraid.content...
Verifying...
Verified /srv/dev-disk-by-uuid-1b5e3b98-4dd5-4690-9f40-a9570d4b379f/snapraid.content in 0 seconds
Verified /srv/dev-disk-by-uuid-3b2a06c9-5f46-4648-9d45-135e393c6efe/snapraid.content in 0 seconds


SYNC finished [Sun Jan 4 12:58:27 CET 2026]

SnapRAID SCRUB [Sun Jan 4 12:58:27 CET 2026]

SCRUB Previous Blocks [Sun Jan 4 12:58:27 CET 2026]

Self test...
Loading state from /srv/dev-disk-by-uuid-1b5e3b98-4dd5-4690-9f40-a9570d4b379f/snapraid.content...
Using 1 MiB of memory for the file-system.
Initializing...
Using 48 MiB of memory for 64 cached blocks.
Selecting...
Scrubbing...
   DATA 82% | **************************************************
 parity  1% | *
   raid 10% | ******
   hash  4% | **
  sched  0% |
   misc  0% |
            |______________________________________________________________
                           wait time (total, less is better)
SCRUB - Everything OK
Saving state to /srv/dev-disk-by-uuid-1b5e3b98-4dd5-4690-9f40-a9570d4b379f/snapraid.content...
Saving state to /srv/dev-disk-by-uuid-3b2a06c9-5f46-4648-9d45-135e393c6efe/snapraid.content...
Verifying...
Verified /srv/dev-disk-by-uuid-1b5e3b98-4dd5-4690-9f40-a9570d4b379f/snapraid.content in 0 seconds
Verified /srv/dev-disk-by-uuid-3b2a06c9-5f46-4648-9d45-135e393c6efe/snapraid.content in 0 seconds


SCRUB finished [Sun Jan 4 12:58:28 CET 2026]

Postprocessing
SnapRAID Smart

SnapRAID SMART report:
   Temp  Power   Error   FP Size
      C OnDays   Count        TB  Serial  Device    Disk
      0      -       -  SSD  0.0  -  /dev/sdb  DATA
      0      -       -  SSD  0.0  -  /dev/sdc  parity
      -      -       -  n/a    -  -  /dev/sr0  -
      0      -       -  SSD  0.0  -  /dev/sda  -
The FP column is the estimated probability (in percentage) that the disk
is going to fail in the next year.
Probability that at least one disk is going to fail in the next year is 0%.

All jobs ended. [Sun Jan 4 12:58:28 CET 2026]

Total time elapsed for SnapRAID: 0hrs 0min 3sec
```

</details>

---

| ← Previous | Home | Next → |
| :--- | :---: | ---: |
| [Installation](installation.md) | [README](../README.md) | [Notifications](notifications.md) |
