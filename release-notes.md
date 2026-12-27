# Version 3.5 - Sweet Parity O' Mine

Version 3.5 is here! This release focuses on **reliability, CLI flexibility, cleaner email reports, and better notification control**, alongside a major investment in automated testing and documentation.

A big thank you to everyone who reported issues, tested fixes, and contributed to this release!

## Major Changes

### New CLI Arguments

Three new command-line flags give you finer control over individual runs without having to edit your configuration file:

-   **`--dry-run`**: Runs all pre-flight checks and `snapraid diff` with full threshold evaluation, prints whether `SYNC` would proceed or be blocked, and exits without running `SYNC`, `SCRUB`, drive spindown, update checks, or sending any notifications.
-   **`--force-zero`**: Allows syncing zero-length files for a single run, overriding `FORCE_ZERO` in the configuration file (#165).
-   **`--bypass-sync-error`**: Skips the previous sync integrity error check and continues the run (#163).

### Responsive HTML Email Reports

Email reports have been upgraded so they stay readable on narrow and mobile screens without breaking layout:

-   **SMART Tables**: `### SnapRAID Smart` output is now rendered as a clean, neutral, horizontally scrollable HTML table.
-   **Visual Histograms & Charts**: `### SnapRAID Status` scrub histograms and `SCRUB`/`SYNC` `wait time (total, less is better)` charts are rendered as neutral horizontal bars inside a single outer frame.
-   **Scrollable Code Blocks**: Remaining `<pre>` blocks are wrapped in horizontally scrollable containers.

### Reliability & Safety Hardening

Several critical edge cases around failure detection, exit codes, and container recovery have been fixed:

-   **Accurate Sync & Scrub Failure Detection**: `SYNC` and `SCRUB` completion markers are now gated on actual `snapraid` exit codes (`0`) and strictly anchored. Runs with `PREHASH=1` or `SCRUB_NEW=1` that encounter file/I/O/data errors or abort mid-job can no longer be falsely marked as `[COMPLETED]` or trigger subsequent steps (#173).
-   **Preserved Exit Codes & Interrupt Recovery**: `final_cleanup()` now preserves the script's real exit code in non-interactive shells, and Docker services are marked stopped before pausing so interrupting the script (`SIGINT`) properly resumes partially stopped containers.
-   **Full Multi-Parity Parsing**: Hardened parity and content file extraction to strictly support up to 6 parity levels (`1-parity` through `6-parity`), `z-parity`, split parity, tab/space delimiters, paths with spaces, and inline/indented comments (#166).

### Configuration Changes

-   **Config Update Required**: `CONFIG_VERSION` has been bumped to `"3.5"`. Please update your `script-config.conf` to include the new `APPRISE_ON_ERROR_ONLY` option (default `0`).
-   **Improved Config Comments**: Clarified comments around Apprise options and `SYNC_WARN_THRESHOLD` for handling recurring threshold warnings automatically.

## New Features

-   **Apprise Error-Only Mode (`APPRISE_ON_ERROR_ONLY`)**: Suppress Apprise notifications on successful runs while still receiving warnings and errors (#162). Note: `APPRISE_EMAIL` is not affected by this setting.
-   **Per-Action Elapsed Time**: `DIFF`, `SYNC`, `SCRUB`, and `TOUCH` finished lines now report how long each action took (e.g. `[2m 14s]`), while start headers continue to show wall-clock timestamps.
-   **Email Address Validation**: Validates configured email addresses before attempting to send notifications (thanks to @tehniemer in #159).

## Improvements & Fixes

-   **Apprise Initialization & Discovery**: Fixed a bug where Apprise initialization was skipped when used without Healthchecks, Telegram, Discord, or Check Updates (#169). The script now checks system `PATH` and standard binary locations before falling back to `pipx`/`apt-get`, and guards all Apprise calls with clear error logging if the binary is missing.
-   **Debian/Ubuntu SnapRAID Version Detection**: Uses `dpkg-query` to read the installed SnapRAID version on Debian/Ubuntu systems (fixing `snapraid -V` issues on current Debian packages), with a fallback to the `snapraid` binary on other systems.
-   **Notification Channel Fixes**:
    -   Fixed Telegram JSON encoding with `jq` to safely handle multiline output and quotes.
    -   Fixed Discord's 2000-character message limit check to account for code-fence overhead.
    -   Fixed Apprise URL formatting when a URL already contains query parameters (`?`).
    -   Replaced `sed`-based email subject prepending with a delimiter-safe method (handles `:` in `EMAIL_SUBJECT_PREFIX`).
-   **Threshold & Count Edge Cases**: Fixed bogus threshold violations / `bc` errors when `DEL_THRESHOLD=0` or `UP_THRESHOLD=0` with zero matching files, and hardened `get_counts()` for non-UTF-8 filenames and duplicate summary lines.
-   **Better Onboarding Error Messages**: Improved error messages when parity/content files are missing or array status is unknown, reminding users that new arrays must be initialized manually with `snapraid sync` first.
-   **General Hardening**: Improved `RETENTION_DAYS` cleanup safety, `hd-idle` existence checks for `SPINDOWN=1`, early fatal exit handling (truncating temp logs and validating email before exiting), and quote-safe paths in `show_snapraid_info()`.

## Documentation & Under the Hood

-   **Restructured Documentation**: Streamlined `README.md` and organized detailed guides into dedicated pages under `docs/` (Installation, Usage & Options, Notifications, Advanced Features, and Troubleshooting), including updated multi-parity documentation.
-   **Automated Test Suite & CI**: Added a comprehensive Bats test suite (225 tests) with GitHub Actions CI, `kcov` coverage reporting, `shellcheck` enforcement, and consistent `shfmt` formatting across the script.

---

**Full Changelog**: https://github.com/auanasgheps/snapraid-aio-script/compare/v3.4...v3.5
