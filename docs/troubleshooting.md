[← Back to README](../README.md) · [Installation](installation.md) · [Usage & Options](usage-and-options.md) · [Notifications](notifications.md) · [Advanced Features](advanced-features.md) · **Troubleshooting**

# Troubleshooting & Common Errors

If the script stops unexpectedly, check the console output or `/tmp/snapRAID.out` (or your configured `SNAPRAID_LOG_DIR`) for these common messages.

---

## Common Error Messages

### `Script configuration file not found!`
The configuration file—either the default `script-config.conf` in the script's directory or the path passed via `--config`—is missing. Verify the file exists and the path is spelled correctly.

### `Please update your config file...`
The `CONFIG_VERSION` in your `script-config.conf` does not match `SNAPSCRIPTVERSION` in `snapraid-aio-script.sh`. When upgrading, migrate your settings into the new `script-config.conf` from the release archive rather than reusing an older config file. See [Upgrading](installation.md#upgrading).

### `SnapRAID binary not found in PATH`
The `snapraid` executable is not installed or not reachable in `PATH`. If `snapraid` is installed in a non-standard location, set `SNAPRAID_BIN` under `SYSTEM CONFIGURATION` in `script-config.conf`.

### `The script has detected SnapRAID is already running`
Another `snapraid` process is currently active. The script aborts to prevent data corruption or lock conflicts. Wait for the other job to finish before re-running.

### `Stopping the script because the previous SnapRAID sync did not complete correctly`
Your array is not in a clean synced state (for example, an interrupted sync or a brand-new array that has never been synced).
- For a new array, run `snapraid sync` manually once (see [First Run](installation.md#first-run)).
- For an interrupted sync, investigate and resolve the issue manually, or pass `--bypass-sync-error` if you are certain the data is safe.

### `Parity/Content file (...) not found!`
A required parity or content file listed in your SnapRAID configuration is missing. This commonly happens when a drive is not mounted, or when running the script on an uninitialized array before the first manual `snapraid sync`.

### `This script must be run as root`
Root or `sudo` privileges are required to access raw disks, run SnapRAID, and manage Docker services.

### `Stopping the script due to multiple SnapRAID configuration files (OMV7 and later)`
Multiple `.conf` files were detected in `/etc/snapraid/`. Set `SNAPRAID_CONF` explicitly in `script-config.conf` to the array configuration you want this script to manage.

---

## Disk Spindown Errors

### `hd-idle cannot spindown scsi disk /dev//dev/sda:`
This indicates the outdated `hd-idle` package from the default Debian/Ubuntu repository is installed. Remove it and install `adelolmo/hd-idle` by following the [Disk Spindown setup instructions](advanced-features.md#automatic-disk-spindown-hd-idle).

---

## Reporting Issues

If you encounter a bug or unexpected behavior not covered above:

1. Run a dry check with `./snapraid-aio-script.sh --dry-run` to inspect pre-flight and `diff` behavior.
2. Collect the relevant output from `/tmp/snapRAID.out` (or your `SNAPRAID_LOG_DIR`).
3. Open an issue on [GitHub Issues](https://github.com/auanasgheps/snapraid-aio-script/issues).

---

| ← Previous | Home | Next → |
| :--- | :---: | ---: |
| [Advanced Features](advanced-features.md) | [README](../README.md) | [README](../README.md) |
