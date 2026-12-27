[← Back to README](../README.md) · **Installation** · [Usage & Options](usage-and-options.md) · [Notifications](notifications.md) · [Advanced Features](advanced-features.md) · [Troubleshooting](troubleshooting.md)

# Installation & Upgrade

This guide covers system requirements, OpenMediaVault integration, manual installation, first-run preparation, and upgrading from older versions.

---

## Requirements

### Automatically Installed Dependencies (Debian / Ubuntu)

If you are running a Debian-based distribution with `apt`, the script automatically installs the following packages when needed:

| Dependency | Purpose | Link |
| :--- | :--- | :--- |
| `python3-markdown` | Formats HTML email reports | [Debian Package](https://packages.debian.org/bullseye/python3-markdown) |
| `curl` | Sends pings to Healthchecks.io and checks for script updates | — |
| `jq` | Lightweight JSON processor used for Discord notifications | [Debian Package](https://packages.debian.org/bullseye/jq) |
| `bc` | Floating-point comparisons (e.g., `ADD_DEL_THRESHOLD`) | [Debian Package](https://packages.debian.org/bullseye/bc) |
| `Apprise` (via `pipx`) | Sends notifications and emails to 100+ services | [Apprise](https://github.com/caronc/apprise) · [pipx](https://github.com/pypa/pipx) |

> [!NOTE]
> **First-time Apprise installation:** When the script installs Apprise via `pipx` for the first time, it will exit and ask you to restart it manually. This is required because `pipx` updates `PATH` in a new shell session; otherwise Apprise would not be found during that run.

### Manual Dependencies

If you enable automatic disk spindown (`SPINDOWN=1`), you must install these manually:

- `hd-idle` — Spins down disks after SnapRAID operations ([adelolmo/hd-idle](https://github.com/adelolmo/hd-idle)). See [Disk Spindown setup](advanced-features.md#automatic-disk-spindown-hd-idle) for required installation steps (Debian's default `hd-idle` package is incompatible).
- `smartmontools` — Used by the spindown logic to check disk power state ([smartmontools.com](https://smartmontools.com)), available in standard Linux distribution repositories.

---

## OpenMediaVault (OMV) Users

> [!TIP]
> **OMV8 Plugin:** If you run OpenMediaVault 8, install the `openmediavault-snapraid-aio` plugin from the official repository. It packages this exact script with full WebGUI configuration so you do not need to edit `script-config.conf` manually.

### Running on OMV7 and Later

Since OMV7, the OpenMediaVault SnapRAID plugin supports multiple arrays, meaning SnapRAID configuration files under `/etc/snapraid/` no longer have a single fixed filename.

- If **one** `.conf` file exists in `/etc/snapraid/`, the script detects and uses it automatically.
- If **multiple** `.conf` files exist in `/etc/snapraid/`, the script stops and prompts you to set `SNAPRAID_CONF` explicitly in `script-config.conf`.

---

## Automated Installation & Upgrade (Recommended)

Run the installer script to install the latest release into `/usr/sbin/snapraid-aio` (or auto-detect and upgrade an existing installation in place):

```bash
curl -fsSL https://raw.githubusercontent.com/auanasgheps/snapraid-aio-script/master/install.sh | sudo bash
```

On upgrades, `install.sh`:
- Backs up your existing `snapraid-aio-script.sh` and `script-config.conf` directly in the install directory (`*.bak.<version>`).
- Verifies release checksums (`SHA256SUMS`) when published and validates syntax with `bash -n`.
- Migrates your existing user settings verbatim into the new `script-config.conf` template (never executing/sourcing the old config), including legacy `v3.3.x` `script-config.sh` files, keeps newly added options at their defaults, and warns about any unrecognized/removed keys.
- Leaves state files (`snapRAID.warnCount`, `snapRAID.scrubCount`) untouched.
- Refuses to overwrite package-managed installations (such as `openmediavault-snapraid-aio`).

Common options:

```bash
# Install to a custom directory
curl -fsSL https://raw.githubusercontent.com/auanasgheps/snapraid-aio-script/master/install.sh | sudo bash -s -- --dir /opt/snapraid-aio-script

# Preview an upgrade and config migration without writing changes
curl -fsSL https://raw.githubusercontent.com/auanasgheps/snapraid-aio-script/master/install.sh | sudo bash -s -- --dry-run

# Install a specific release tag
curl -fsSL https://raw.githubusercontent.com/auanasgheps/snapraid-aio-script/master/install.sh | sudo bash -s -- --version v3.5

# Offline install/upgrade from an extracted release directory
sudo ./install.sh --source-dir /path/to/extracted-release
```

After a fresh install, configure `/usr/sbin/snapraid-aio/script-config.conf` and schedule a daily run:
- **OpenMediaVault:** Go to **System > Scheduled Tasks** and create a daily task.
- **Standard Linux (`crontab -e`):** Add a cron entry, for example to run daily at midnight:
  ```cron
  0 0 * * * /usr/sbin/snapraid-aio/snapraid-aio-script.sh
  ```

---

## Manual / Offline Installation

Use this only if you prefer not to run `install.sh` or are installing in an offline environment without `--source-dir`.

1. **Install dependencies manually** if your distribution does not use `apt` (see [Requirements](#requirements)).
2. **Download** the latest archive from [Releases](https://github.com/auanasgheps/snapraid-aio-script/releases).
3. **Extract** the archive to your preferred directory, for example `/usr/sbin/snapraid-aio`.
4. **Make the script executable:**
   ```bash
   chmod +x snapraid-aio-script.sh
   ```
   > **Note:** A non-root user can run the script if granted `sudo` privileges.
5. **Configure `script-config.conf`:**
   - Every option is documented inline; the defaults are reasonable starting points.
   - Keep existing `""` or `''` quotes around values when filling in your settings.
   - See [Usage & Options](usage-and-options.md) and [Notifications](notifications.md) for details on each setting.
6. **Schedule a daily run:**
   - **OpenMediaVault:** Go to **System > Scheduled Tasks** and create a daily task.
   - **Standard Linux (`crontab -e`):** Add a cron entry, for example to run daily at midnight:
     ```cron
     0 0 * * * /usr/sbin/snapraid-aio/snapraid-aio-script.sh
     ```
     You can use [Crontab Guru](https://crontab.guru/) to choose a schedule, and append [command-line arguments](usage-and-options.md#command-line-arguments) if needed.

Tested on **Debian 13** and **OpenMediaVault 8**, and compatible with other Linux distributions (you may need to adjust `SNAPRAID_BIN` or `MAIL_BIN` in `script-config.conf`).

---

## First Run

If you are starting with a brand-new array or empty disks, **run `snapraid sync` manually once** before scheduling this script. The script expects existing SnapRAID parity and content files and will stop if they are not present yet.

You can validate your configuration without modifying the array or sending notifications by running:

```bash
./snapraid-aio-script.sh --dry-run
```

---

## Upgrading

The recommended way to upgrade is to re-run `install.sh` (see [Automated Installation & Upgrade](#automated-installation--upgrade-recommended)), which backs up your old files and migrates your existing `script-config.conf` into the new template automatically.

If upgrading **manually**, do not reuse your old `script-config.conf`. The script checks `CONFIG_VERSION` against `SNAPSCRIPTVERSION` at startup and exits if they do not match. Copy your preferences into the new `script-config.conf` included in the release archive instead.

---

| ← Previous | Home | Next → |
| :--- | :---: | ---: |
| [README](../README.md) | [README](../README.md) | [Usage & Options](usage-and-options.md) |
