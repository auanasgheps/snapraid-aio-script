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
