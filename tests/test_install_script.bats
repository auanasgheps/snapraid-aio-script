#!/usr/bin/env bats

INSTALL_SCRIPT="$(realpath "$(dirname "$BATS_TEST_FILENAME")/../install.sh")"

setup() {
  SRC_DIR="$BATS_TEST_TMPDIR/src"
  DEST_DIR="$BATS_TEST_TMPDIR/dest"
  mkdir -p "$SRC_DIR"

  cat >"$SRC_DIR/version" <<'EOF'
3.5
EOF

  cat >"$SRC_DIR/LICENSE" <<'EOF'
MIT License
EOF

  cat >"$SRC_DIR/snapraid-aio-script.sh" <<'EOF'
#!/usr/bin/env bash
SNAPSCRIPTVERSION="3.5"
echo "ok"
EOF
  chmod +x "$SRC_DIR/snapraid-aio-script.sh"

  cat >"$SRC_DIR/script-config.conf" <<'EOF'
CONFIG_VERSION="3.5" #DEV VERSION
####################### USER CONFIGURATION START #######################
EMAIL_ADDRESS="destination-email-goes-here"
APPRISE=0
APPRISE_URL=()
APPRISE_ON_ERROR_ONLY=0
APPRISE_EMAIL_URL=''
IGNORE_PATTERN=()
DEL_THRESHOLD=500
SNAPRAID_LOG_DIR="$HOME"
SERVICES="container1 container2 container3"
####################### USER CONFIGURATION END #######################
####################### SYSTEM CONFIGURATION #######################
SNAPRAID_BIN="$(command -v snapraid)"
MAIL_BIN="/usr/bin/mailx"
CHK_FAIL=0
EMAIL_SUBJECT_PREFIX="(SnapRAID on $(hostname))"
SYNC_WARN_FILE="$CURRENT_DIR/snapRAID.warnCount"
TMP_OUTPUT="/tmp/snapRAID.out"
SNAPRAID_LOG="/var/log/snapraid.log"
SECONDS=0
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin
EOF
}

create_old_install() {
  local old_ver="${1:-3.4}"
  mkdir -p "$DEST_DIR"
  cat >"$DEST_DIR/snapraid-aio-script.sh" <<EOF
#!/usr/bin/env bash
SNAPSCRIPTVERSION="${old_ver}"
echo "old"
EOF
  chmod 0755 "$DEST_DIR/snapraid-aio-script.sh"

  cat >"$DEST_DIR/version" <<EOF
${old_ver}
EOF

  cat >"$DEST_DIR/snapRAID.warnCount" <<'EOF'
2
EOF
  cat >"$DEST_DIR/snapRAID.scrubCount" <<'EOF'
4
EOF
}

@test "install.sh: --help prints usage and exits 0" {
  run bash "$INSTALL_SCRIPT" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]]
  [[ "$output" == *"--dir"* ]]
  [[ "$output" == *"--source-dir"* ]]
}

@test "install.sh: unknown option exits 1" {
  run bash "$INSTALL_SCRIPT" --bogus-flag
  [ "$status" -eq 1 ]
  [[ "$output" == *"Unknown option: --bogus-flag"* ]]
}

@test "install.sh: fresh install copies files with expected permissions" {
  run bash "$INSTALL_SCRIPT" --source-dir "$SRC_DIR" --dir "$DEST_DIR"
  [ "$status" -eq 0 ]
  [ -f "$DEST_DIR/snapraid-aio-script.sh" ]
  [ -f "$DEST_DIR/script-config.conf" ]
  [ -f "$DEST_DIR/version" ]
  [ -f "$DEST_DIR/LICENSE" ]
  [ "$(stat -c '%a' "$DEST_DIR/snapraid-aio-script.sh")" = "755" ]
  [ "$(stat -c '%a' "$DEST_DIR/script-config.conf")" = "640" ]
  [[ "$output" == *"Installed snapraid-aio-script 3.5 to ${DEST_DIR}"* ]]
  [[ "$output" == *"Next steps:"* ]]
}

@test "install.sh: fresh install --dry-run creates no files" {
  run bash "$INSTALL_SCRIPT" --source-dir "$SRC_DIR" --dir "$DEST_DIR" --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"[DRY RUN] Would perform fresh install"* ]]
  [ ! -e "$DEST_DIR" ]
}

@test "install.sh: upgrade 3.4 to 3.5 migrates values, adds new default, backs up, keeps state" {
  create_old_install "3.4"
  cat >"$DEST_DIR/script-config.conf" <<'EOF'
CONFIG_VERSION="3.4"
####################### USER CONFIGURATION START #######################
EMAIL_ADDRESS="admin@example.com"
APPRISE=1
APPRISE_URL=("discord://abc" "tgram://123/456")
APPRISE_EMAIL_URL='mailtos://_?user=me&pass=s3cr3t!&smtp=smtp.example.com'
IGNORE_PATTERN=("*.tmp")
DEL_THRESHOLD=250
SNAPRAID_LOG_DIR="$HOME"
SERVICES="plex $(touch /tmp/should_never_exist_test_marker)"
####################### USER CONFIGURATION END #######################
####################### SYSTEM CONFIGURATION #######################
SNAPRAID_BIN="$(command -v snapraid)"
MAIL_BIN="/usr/bin/custom-mailx"
CHK_FAIL=1
EMAIL_SUBJECT_PREFIX="[NAS:Prod] SnapRAID"
SYNC_WARN_FILE="/old/path/warnCount"
TMP_OUTPUT="/tmp/snapRAID.out"
SNAPRAID_LOG="/var/log/snapraid.log"
SECONDS=99
PATH=/usr/bin
EOF
  chmod 0600 "$DEST_DIR/script-config.conf"
  rm -f /tmp/should_never_exist_test_marker

  run bash "$INSTALL_SCRIPT" --source-dir "$SRC_DIR" --dir "$DEST_DIR"
  [ "$status" -eq 0 ]

  # Ensure old config was NEVER sourced/executed
  [ ! -e /tmp/should_never_exist_test_marker ]

  # Backups exist directly in target dir
  [ -f "$DEST_DIR/script-config.conf.bak.3.4" ]
  [ -f "$DEST_DIR/snapraid-aio-script.sh.bak.3.4" ]

  # Existing config permissions preserved
  [ "$(stat -c '%a' "$DEST_DIR/script-config.conf")" = "600" ]

  # State files untouched
  [ "$(cat "$DEST_DIR/snapRAID.warnCount")" = "2" ]
  [ "$(cat "$DEST_DIR/snapRAID.scrubCount")" = "4" ]

  # Check migrated values and new defaults
  grep -qF 'CONFIG_VERSION="3.5"' "$DEST_DIR/script-config.conf"
  grep -qF 'EMAIL_ADDRESS="admin@example.com"' "$DEST_DIR/script-config.conf"
  grep -qF 'APPRISE=1' "$DEST_DIR/script-config.conf"
  grep -qF 'APPRISE_URL=("discord://abc" "tgram://123/456")' "$DEST_DIR/script-config.conf"
  grep -qF 'APPRISE_ON_ERROR_ONLY=0' "$DEST_DIR/script-config.conf"
  grep -qF "APPRISE_EMAIL_URL='mailtos://_?user=me&pass=s3cr3t!&smtp=smtp.example.com'" "$DEST_DIR/script-config.conf"
  grep -qF 'DEL_THRESHOLD=250' "$DEST_DIR/script-config.conf"
  grep -qF 'SNAPRAID_LOG_DIR="$HOME"' "$DEST_DIR/script-config.conf"
  grep -qF 'SERVICES="plex $(touch /tmp/should_never_exist_test_marker)"' "$DEST_DIR/script-config.conf"
  grep -qF 'MAIL_BIN="/usr/bin/custom-mailx"' "$DEST_DIR/script-config.conf"
  grep -qF 'EMAIL_SUBJECT_PREFIX="[NAS:Prod] SnapRAID"' "$DEST_DIR/script-config.conf"

  # Internal runtime vars come from new template
  grep -qF 'CHK_FAIL=0' "$DEST_DIR/script-config.conf"
  grep -qF 'SYNC_WARN_FILE="$CURRENT_DIR/snapRAID.warnCount"' "$DEST_DIR/script-config.conf"
  grep -qF 'SECONDS=0' "$DEST_DIR/script-config.conf"

  # Summary mentions new option
  [[ "$output" == *"Upgrade complete: 3.4 -> 3.5"* ]]
  [[ "$output" == *"APPRISE_ON_ERROR_ONLY=0"* ]]
}

@test "install.sh: multiline arrays, CRLF, duplicate keys, and unknown keys handled" {
  create_old_install "3.4"
  printf '%s\r\n' \
    'CONFIG_VERSION="3.4"' \
    '####################### USER CONFIGURATION START #######################' \
    'EMAIL_ADDRESS="first@example.com"' \
    'EMAIL_ADDRESS="second@example.com"' \
    'APPRISE_URL=(' \
    '  "discord://one"' \
    '  "tgram://two"' \
    ')' \
    'OLD_REMOVED_OPTION="keep-in-backup"' \
    '####################### USER CONFIGURATION END #######################' \
    >"$DEST_DIR/script-config.conf"

  run bash "$INSTALL_SCRIPT" --source-dir "$SRC_DIR" --dir "$DEST_DIR"
  [ "$status" -eq 0 ]

  # No CR characters remain in output config
  ! grep -q $'\r' "$DEST_DIR/script-config.conf"

  # Last duplicate key wins
  grep -qF 'EMAIL_ADDRESS="second@example.com"' "$DEST_DIR/script-config.conf"
  ! grep -qF 'EMAIL_ADDRESS="first@example.com"' "$DEST_DIR/script-config.conf"

  # Multiline array preserved
  grep -qF '"discord://one"' "$DEST_DIR/script-config.conf"
  grep -qF '"tgram://two"' "$DEST_DIR/script-config.conf"

  # Unknown option warned and not injected
  ! grep -qF 'OLD_REMOVED_OPTION' "$DEST_DIR/script-config.conf"
  [[ "$output" == *"OLD_REMOVED_OPTION"* ]]
  [[ "$output" == *"WARNING: Unrecognized options"* ]]
}

@test "install.sh: legacy config without section markers still migrates matching keys" {
  create_old_install "3.3"
  cat >"$DEST_DIR/script-config.conf" <<'EOF'
CONFIG_VERSION="3.3"
EMAIL_ADDRESS="legacy@example.com"
DEL_THRESHOLD=42
EOF

  run bash "$INSTALL_SCRIPT" --source-dir "$SRC_DIR" --dir "$DEST_DIR"
  [ "$status" -eq 0 ]
  grep -qF 'CONFIG_VERSION="3.5"' "$DEST_DIR/script-config.conf"
  grep -qF 'EMAIL_ADDRESS="legacy@example.com"' "$DEST_DIR/script-config.conf"
  grep -qF 'DEL_THRESHOLD=42' "$DEST_DIR/script-config.conf"
  grep -qF 'APPRISE_ON_ERROR_ONLY=0' "$DEST_DIR/script-config.conf"
}

@test "install.sh: same version is a no-op unless --force is given" {
  create_old_install "3.5"
  cp "$SRC_DIR/script-config.conf" "$DEST_DIR/script-config.conf"

  run bash "$INSTALL_SCRIPT" --source-dir "$SRC_DIR" --dir "$DEST_DIR"
  [ "$status" -eq 0 ]
  [[ "$output" == *"already installed"* ]]
  [ ! -e "$DEST_DIR/script-config.conf.bak.3.5" ]

  run bash "$INSTALL_SCRIPT" --source-dir "$SRC_DIR" --dir "$DEST_DIR" --force
  [ "$status" -eq 0 ]
  [[ "$output" == *"Upgrade complete: 3.5 -> 3.5"* ]]
  [ -f "$DEST_DIR/script-config.conf.bak.3.5" ]
}

@test "install.sh: --config-only migrates config without replacing script" {
  create_old_install "3.4"
  cat >"$DEST_DIR/script-config.conf" <<'EOF'
CONFIG_VERSION="3.4"
####################### USER CONFIGURATION START #######################
EMAIL_ADDRESS="only@example.com"
####################### USER CONFIGURATION END #######################
EOF

  run bash "$INSTALL_SCRIPT" --source-dir "$SRC_DIR" --dir "$DEST_DIR" --config-only
  [ "$status" -eq 0 ]
  [[ "$output" == *"Config migration complete: 3.4 -> 3.5"* ]]
  grep -qF 'SNAPSCRIPTVERSION="3.4"' "$DEST_DIR/snapraid-aio-script.sh"
  grep -qF 'CONFIG_VERSION="3.5"' "$DEST_DIR/script-config.conf"
  grep -qF 'EMAIL_ADDRESS="only@example.com"' "$DEST_DIR/script-config.conf"
}

@test "install.sh: upgrade --dry-run does not modify target directory" {
  create_old_install "3.4"
  cat >"$DEST_DIR/script-config.conf" <<'EOF'
CONFIG_VERSION="3.4"
####################### USER CONFIGURATION START #######################
EMAIL_ADDRESS="dry@example.com"
####################### USER CONFIGURATION END #######################
EOF

  run bash "$INSTALL_SCRIPT" --source-dir "$SRC_DIR" --dir "$DEST_DIR" --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"[DRY RUN] Would upgrade snapraid-aio-script 3.4 -> 3.5"* ]]
  [[ "$output" == *"APPRISE_ON_ERROR_ONLY=0"* ]]
  grep -qF 'CONFIG_VERSION="3.4"' "$DEST_DIR/script-config.conf"
  [ ! -e "$DEST_DIR/script-config.conf.bak.3.4" ]
}

@test "install.sh: refuses to overwrite package-managed install" {
  create_old_install "3.4"
  local mock_bin="$BATS_TEST_TMPDIR/mock_bin"
  mkdir -p "$mock_bin"
  cat >"$mock_bin/dpkg" <<EOF
#!/usr/bin/env bash
if [ "\$1" = "-S" ]; then
  echo "openmediavault-snapraid-aio: \$2"
  exit 0
fi
exit 1
EOF
  chmod +x "$mock_bin/dpkg"

  PATH="${mock_bin}:${PATH}" run bash "$INSTALL_SCRIPT" --source-dir "$SRC_DIR" --dir "$DEST_DIR"
  [ "$status" -eq 1 ]
  [[ "$output" == *"managed by package 'openmediavault-snapraid-aio'"* ]]
}

@test "install.sh: aborts when source script has invalid bash syntax" {
  cat >"$SRC_DIR/snapraid-aio-script.sh" <<'EOF'
#!/usr/bin/env bash
if [ true
EOF

  run bash "$INSTALL_SCRIPT" --source-dir "$SRC_DIR" --dir "$DEST_DIR"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Syntax check failed"* ]]
  [ ! -e "$DEST_DIR" ]
}

@test "install.sh: partial install uses config version in upgrade message" {
  mkdir -p "$DEST_DIR"
  cat >"$DEST_DIR/script-config.conf" <<'EOF'
CONFIG_VERSION="3.4"
####################### USER CONFIGURATION START #######################
EMAIL_ADDRESS="partial@example.com"
####################### USER CONFIGURATION END #######################
EOF

  run bash "$INSTALL_SCRIPT" --source-dir "$SRC_DIR" --dir "$DEST_DIR"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Upgrade complete: 3.4 -> 3.5"* ]]
  [ -f "$DEST_DIR/snapraid-aio-script.sh" ]
  grep -qF 'EMAIL_ADDRESS="partial@example.com"' "$DEST_DIR/script-config.conf"
}

@test "install.sh: backup_file appends timestamp suffix on collision" {
  create_old_install "3.4"
  cat >"$DEST_DIR/script-config.conf" <<'EOF'
CONFIG_VERSION="3.4"
####################### USER CONFIGURATION START #######################
EMAIL_ADDRESS="collide@example.com"
####################### USER CONFIGURATION END #######################
EOF
  touch "$DEST_DIR/script-config.conf.bak.3.4"

  run bash "$INSTALL_SCRIPT" --source-dir "$SRC_DIR" --dir "$DEST_DIR"
  [ "$status" -eq 0 ]
  local count
  count="$(find "$DEST_DIR" -maxdepth 1 -name 'script-config.conf.bak.3.4*' | wc -l)"
  [ "$count" -eq 2 ]
}

@test "install.sh: replaces multiline default array in new template with old single-line array" {
  cat >"$SRC_DIR/script-config.conf" <<'EOF'
CONFIG_VERSION="3.5"
####################### USER CONFIGURATION START #######################
APPRISE_URL=(
  "default-one"
  "default-two"
)
DEL_THRESHOLD=500
####################### USER CONFIGURATION END #######################
EOF
  create_old_install "3.4"
  cat >"$DEST_DIR/script-config.conf" <<'EOF'
CONFIG_VERSION="3.4"
####################### USER CONFIGURATION START #######################
APPRISE_URL=("custom-only")
DEL_THRESHOLD=100
####################### USER CONFIGURATION END #######################
EOF

  run bash "$INSTALL_SCRIPT" --source-dir "$SRC_DIR" --dir "$DEST_DIR"
  [ "$status" -eq 0 ]
  grep -qF 'APPRISE_URL=("custom-only")' "$DEST_DIR/script-config.conf"
  ! grep -qF '"default-one"' "$DEST_DIR/script-config.conf"
  ! grep -qF '"default-two"' "$DEST_DIR/script-config.conf"
  grep -qF 'DEL_THRESHOLD=100' "$DEST_DIR/script-config.conf"
  bash -n "$DEST_DIR/script-config.conf"
}

@test "install.sh: fetch_release verifies SHA256SUMS and aborts on mismatch" {
  local pkg_root="$BATS_TEST_TMPDIR/pkg_root"
  local pkg_dir="${pkg_root}/repo-v3.5"
  local tarball="$BATS_TEST_TMPDIR/release.tar.gz"
  local sums_ok="$BATS_TEST_TMPDIR/SHA256SUMS.ok"
  local sums_bad="$BATS_TEST_TMPDIR/SHA256SUMS.bad"
  local mock_bin="$BATS_TEST_TMPDIR/mock_curl_bin"

  mkdir -p "$pkg_dir" "$mock_bin"
  cp "$SRC_DIR/snapraid-aio-script.sh" "$SRC_DIR/script-config.conf" "$SRC_DIR/version" "$pkg_dir/"
  tar -czf "$tarball" -C "$pkg_root" "repo-v3.5"

  (cd "$pkg_dir" && sha256sum snapraid-aio-script.sh script-config.conf version >"$sums_ok")
  sed 's/^[0-9a-f]/0/' "$sums_ok" >"$sums_bad"

  cat >"$mock_bin/curl" <<EOF
#!/usr/bin/env bash
out=""
url=""
while [[ \$# -gt 0 ]]; do
  case "\$1" in
    -o) out="\$2"; shift 2 ;;
    -m|--retry) shift 2 ;;
    -*) shift ;;
    *) url="\$1"; shift ;;
  esac
done
case "\$url" in
  *releases/latest*)
    echo '{"tag_name":"v3.5","tarball_url":"https://example.test/release.tar.gz","assets":[{"name":"SHA256SUMS","browser_download_url":"https://example.test/SHA256SUMS"}]}'
    ;;
  *release.tar.gz*)
    cp "${tarball}" "\$out"
    ;;
  *SHA256SUMS*)
    cp "\${MOCK_SUMS_FILE}" "\$out"
    ;;
  *)
    exit 1
    ;;
esac
EOF
  chmod +x "$mock_bin/curl"

  # Matching checksum succeeds
  MOCK_SUMS_FILE="$sums_ok" PATH="${mock_bin}:${PATH}" \
    run bash "$INSTALL_SCRIPT" --dir "$DEST_DIR"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Verifying release checksums..."* ]]
  [[ "$output" == *"Installed snapraid-aio-script 3.5"* ]]

  # Mismatched checksum aborts without modifying a fresh dir
  local bad_dest="$BATS_TEST_TMPDIR/bad_dest"
  MOCK_SUMS_FILE="$sums_bad" PATH="${mock_bin}:${PATH}" \
    run bash "$INSTALL_SCRIPT" --dir "$bad_dest"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Checksum verification failed"* ]]
  [ ! -e "$bad_dest" ]

  # Failed SHA256SUMS download aborts (fail closed)
  local fail_dest="$BATS_TEST_TMPDIR/fail_dest"
  MOCK_SUMS_FILE="/nonexistent/SHA256SUMS" PATH="${mock_bin}:${PATH}" \
    run bash "$INSTALL_SCRIPT" --dir "$fail_dest"
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not be downloaded"* ]]
  [ ! -e "$fail_dest" ]
}

@test "install.sh: fails with permission error on unwritable target directory" {
  if [ "${EUID:-$(id -u)}" -eq 0 ]; then
    skip "running as root bypasses directory write permissions"
  fi
  local ro_dir="$BATS_TEST_TMPDIR/readonly"
  mkdir -p "$ro_dir"
  chmod 0555 "$ro_dir"

  run bash "$INSTALL_SCRIPT" --source-dir "$SRC_DIR" --dir "$ro_dir/sub"
  chmod 0755 "$ro_dir"
  [ "$status" -eq 1 ]
  [[ "$output" == *"permission denied"* ]]
}

@test "install.sh: migrates legacy v3.3.x script-config.sh to script-config.conf and removes old file" {
  create_old_install "3.3.2"
  cat >"$DEST_DIR/script-config.sh" <<'EOF'
CONFIG_VERSION="3.3.2"
####################### USER CONFIGURATION START #######################
EMAIL_ADDRESS="legacy33@example.com"
DEL_THRESHOLD=77
SNAPRAID_LOG_DIR="$HOME"
####################### USER CONFIGURATION END #######################
####################### SYSTEM CONFIGURATION #######################
SNAPRAID_BIN="/usr/bin/snapraid"
MAIL_BIN="/usr/bin/mailx"
SNAPRAID_CONF_LINES=$(grep -E '^[^#;]' $SNAPRAID_CONF)
CONTENT_FILES=(
  "/var/snapraid/content"
)
EOF
  chmod 0600 "$DEST_DIR/script-config.sh"

  run bash "$INSTALL_SCRIPT" --source-dir "$SRC_DIR" --dir "$DEST_DIR"
  [ "$status" -eq 0 ]

  # Old script-config.sh backed up and removed, new script-config.conf created
  [ -f "$DEST_DIR/script-config.sh.bak.3.3.2" ]
  [ ! -e "$DEST_DIR/script-config.sh" ]
  [ -f "$DEST_DIR/script-config.conf" ]
  [ "$(stat -c '%a' "$DEST_DIR/script-config.conf")" = "600" ]

  # User values migrated, new v3.4/3.5 defaults added
  grep -qF 'CONFIG_VERSION="3.5"' "$DEST_DIR/script-config.conf"
  grep -qF 'EMAIL_ADDRESS="legacy33@example.com"' "$DEST_DIR/script-config.conf"
  grep -qF 'DEL_THRESHOLD=77' "$DEST_DIR/script-config.conf"
  grep -qF 'APPRISE=0' "$DEST_DIR/script-config.conf"
  grep -qF 'APPRISE_ON_ERROR_ONLY=0' "$DEST_DIR/script-config.conf"

  # Unmodified legacy SNAPRAID_BIN upgraded to dynamic command -v lookup
  grep -qF 'SNAPRAID_BIN="$(command -v snapraid)"' "$DEST_DIR/script-config.conf"

  # Removed v3.3.x system vars not carried over
  ! grep -qF 'SNAPRAID_CONF_LINES' "$DEST_DIR/script-config.conf"
  ! grep -qF 'CONTENT_FILES' "$DEST_DIR/script-config.conf"

  [[ "$output" == *"Upgrade complete: 3.3.2 -> 3.5"* ]]
  bash -n "$DEST_DIR/script-config.conf"
}
