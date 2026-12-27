# SnapRAID AIO Script

The definitive all-in-one [SnapRAID](https://github.com/amadvance/snapraid) script on Linux. I hope you'll agree :).

There are many SnapRAID scripts out there, but none had the features I wanted. So I made my own, inspired by existing solutions. It is meant to be run periodically (daily), do the heavy lifting, and send an email you will actually read.

Supports single and multi-parity configurations (up to 6 parity levels, z-parity, and split parity). It is highly customizable and tested with **Debian 13** and **[OpenMediaVault 8](https://github.com/openmediavault/openmediavault)**.

Contributions are welcome!

> [!TIP]
> **OMV and SnapRAID plugin:** If you are an OpenMediaVault 8 user, install the `openmediavault-snapraid-aio` plugin from the official repository—it packages this exact script with WebGUI configuration so you do not need to edit `script-config.conf` manually. I am in charge of this plugin.

---

## Highlights

- **Smart `diff` → `sync` → `scrub` pipeline:** Runs `touch` and `diff`, evaluates deletion/update thresholds (plus optional `ADD_DEL_THRESHOLD` ratio, `SYNC_WARN_THRESHOLD` auto-force, and `IGNORE_PATTERN` exclusions), syncs when safe, and scrubs a configurable portion of the array.
- **Readable reports & alerts:** Sends clean email summaries (full `TOUCH`/`DIFF` lists stripped by default, with optional log retention), plus [Healthchecks.io](https://healthchecks.io), [Apprise](https://github.com/caronc/apprise) (100+ services), Telegram, and Discord.
- **Docker container management:** Automatically pause/unpause or stop/restart local or remote (SSH) containers during SnapRAID operations.
- **Custom hooks & disk spindown:** Run custom pre/post shell commands and optionally spin down disks via `hd-idle`.
- **CLI overrides & dry-run:** Supports `--dry-run`, `--force-sync`, `--force-zero`, `--bypass-sync-error`, and `--config <path>`.

<details>
<summary><strong>Example email report</strong></summary>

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

## Documentation

| Guide | What It Covers |
| :--- | :--- |
| [Installation & Upgrade](docs/installation.md) | System requirements, OMV7/OMV8 plugin & multi-array notes, manual setup, first run, and upgrading |
| [Usage & Options](docs/usage-and-options.md) | Execution flow diagram, CLI arguments, core config options, and sample email report |
| [Notifications](docs/notifications.md) | Email (`mailx`), Apprise (alerts & SMTP email), Healthchecks.io, Telegram/Discord, and hooks |
| [Advanced Features](docs/advanced-features.md) | Local/remote Docker container management, custom hooks, and `hd-idle` disk spindown |
| [Troubleshooting](docs/troubleshooting.md) | Common error messages, `hd-idle` fixes, and reporting issues |

**Start reading:** [Installation & Upgrade →](docs/installation.md)

---

## Quick Start

Install or upgrade in one command (defaults to `/usr/sbin/snapraid-aio` and migrates your existing `script-config.conf` automatically):

```bash
curl -fsSL https://raw.githubusercontent.com/auanasgheps/snapraid-aio-script/master/install.sh | sudo bash
```

Then:
1. Review and customize `/usr/sbin/snapraid-aio/script-config.conf` (defaults are reasonable starting points).
2. If starting with empty disks, run `snapraid sync` manually once, then test with `/usr/sbin/snapraid-aio/snapraid-aio-script.sh --dry-run` before scheduling a daily cron/OMV task.

For full instructions, options (`--dir`, `--dry-run`, `--version`, `--source-dir`), and manual/offline installation, see [Installation & Upgrade](docs/installation.md).

---

## Star History

[![Star History Chart](https://api.star-history.com/svg?repos=auanasgheps/snapraid-aio-script&type=Date)](https://www.star-history.com/#auanasgheps/snapraid-aio-script&Date)

## Credits

All rights belong to the respective creators. This script would not exist without:

- [Zack Reed](https://zackreed.me/snapraid-split-parity-sync-script/) for most of the original script
- [mtompkins](https://gist.github.com/mtompkins/91cf0b8be36064c237da3f39ff5cc49d) for most of the original script
- [sburke](https://zackreed.me/snapraid-split-parity-sync-script/#comment-300) for the Debian 10 fix
- metagliatore (a friend not on GitHub) for helping out on several BASH issues
- [ozboss](https://forum.openmediavault.org/wsc/index.php?user/27331-ozboss/)
- [tehniemer](https://github.com/tehniemer)
- [cmcginty](https://github.com/cmcginty)
- [nzlov](https://github.com/nzlov)
- [Caedis](https://github.com/Caedis)
- [Pushpender](https://github.com/ranapushpender)
- [Phidauex](https://github.com/phidauex)
- [Wastus](https://github.com/Wastus)
- [Jeff47](https://github.com/jeff47)
