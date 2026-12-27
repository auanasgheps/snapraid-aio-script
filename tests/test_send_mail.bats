#!/usr/bin/env bats

source "$(realpath "$(dirname "$BATS_TEST_FILENAME")")/helpers/load_functions.bash"

# Stub side-effects
mklog() { :; }

setup() {
  export PATH="$(realpath "$(dirname "$BATS_TEST_FILENAME")")/mock:$PATH"
  MOCK_APPRISE_LOG="$BATS_TEST_TMPDIR/apprise_mock.log"
  MOCK_MAIL_LOG="$BATS_TEST_TMPDIR/mail_mock.log"
  MOCK_MAIL_BODY="$BATS_TEST_TMPDIR/mail_body.txt"
  export MOCK_APPRISE_LOG MOCK_MAIL_LOG MOCK_MAIL_BODY
  rm -f "$MOCK_APPRISE_LOG" "$MOCK_MAIL_LOG" "$MOCK_MAIL_BODY"

  APPRISE_BIN="$(realpath "$(dirname "$BATS_TEST_FILENAME")")/mock/apprise"
  MAIL_BIN="$(realpath "$(dirname "$BATS_TEST_FILENAME")")/mock/mail"
  TMP_OUTPUT="$BATS_TEST_TMPDIR/snapraid.out"
  echo "test log content" >"$TMP_OUTPUT"

  SUBJECT="[COMPLETED] SnapRAID Job"
  EMAIL_ADDRESS=""
  FROM_EMAIL_ADDRESS="nas@example.com"
  APPRISE_EMAIL=0
  APPRISE_EMAIL_ATTACH=0
  APPRISE_EMAIL_ATTACH_DO=0
  APPRISE_EMAIL_URL="mailto://user:pass@smtp.example.com"
  HOOK_NOTIFICATION=""
}

teardown() {
  rm -f "$MOCK_APPRISE_LOG" "$MOCK_MAIL_LOG" "$MOCK_MAIL_BODY"
}

@test "send_mail: sends via Apprise email without attachment" {
  APPRISE_EMAIL=1

  run send_mail <<'EOF'
# Header
SnapRAID finished successfully.
EOF

  [ "$status" -eq 0 ]
  [[ "$output" =~ "Sending email report using Apprise service" ]]
  [ -f "$MOCK_APPRISE_LOG" ]
  run grep -- "-vv -i html -t \[COMPLETED\] SnapRAID Job" "$MOCK_APPRISE_LOG"
  [ "$status" -eq 0 ]
  run grep "$APPRISE_EMAIL_URL" "$MOCK_APPRISE_LOG"
  [ "$status" -eq 0 ]
}

@test "send_mail: sends via Apprise email with attachment" {
  APPRISE_EMAIL=1
  APPRISE_EMAIL_ATTACH=1
  APPRISE_EMAIL_ATTACH_DO=1

  run send_mail <<'EOF'
SnapRAID with attachment.
EOF

  [ "$status" -eq 0 ]
  [ -f "$MOCK_APPRISE_LOG" ]
  run grep -- "-a $TMP_OUTPUT" "$MOCK_APPRISE_LOG"
  [ "$status" -eq 0 ]
}

@test "send_mail: warns when APPRISE_EMAIL=1 and APPRISE_BIN is not set or not executable" {
  APPRISE_EMAIL=1
  APPRISE_BIN="/nonexistent/apprise"

  run send_mail <<'EOF'
Body text
EOF

  [ "$status" -eq 0 ]
  [[ "$output" =~ "Error: Apprise binary not found or not executable" ]]
  [[ ! "$output" =~ "command not found" ]]
}

@test "send_mail: warns when MAIL_BIN is not set" {
  EMAIL_ADDRESS="admin@example.com"
  MAIL_BIN=""

  run send_mail <<'EOF'
Body text
EOF

  [ "$status" -eq 0 ]
  [[ "$output" =~ "No mail program set in MAIL_BIN" ]]
  [ ! -f "$MOCK_MAIL_LOG" ]
}

@test "send_mail: warns when MAIL_BIN binary does not exist" {
  EMAIL_ADDRESS="admin@example.com"
  MAIL_BIN="/nonexistent/path/to/mail"

  run send_mail <<'EOF'
Body text
EOF

  [ "$status" -eq 0 ]
  [[ "$output" =~ "not found, you must install it" ]]
  [ ! -f "$MOCK_MAIL_LOG" ]
}

@test "send_mail: sends email via MAIL_BIN with headers and recipient" {
  EMAIL_ADDRESS="admin@example.com"

  run send_mail <<'EOF'
Report body line 1
Report body line 2
EOF

  [ "$status" -eq 0 ]
  [[ "$output" =~ "Sending email report to **admin@example.com**" ]]
  [ -f "$MOCK_MAIL_LOG" ]
  run grep "admin@example.com" "$MOCK_MAIL_LOG"
  [ "$status" -eq 0 ]
  run grep -- "-r nas@example.com" "$MOCK_MAIL_LOG"
  [ "$status" -eq 0 ]
  run grep "Content-Type: text/html" "$MOCK_MAIL_LOG"
  [ "$status" -eq 0 ]
}

@test "send_mail: invokes HOOK_NOTIFICATION script when executable" {
  local hook_script="$BATS_TEST_TMPDIR/notify_hook.sh"
  cat >"$hook_script" <<'EOF'
#!/bin/sh
echo "HOOK CALLED: $1 | $2" > "${BATS_TEST_TMPDIR}/hook.log"
EOF
  chmod +x "$hook_script"
  HOOK_NOTIFICATION="$hook_script"

  # Stub command_exists and runuser/sudo
  command_exists() { return 1; }
  sudo() {
    shift 2 # skip -u <user>
    "$@"
  }

  run send_mail <<'EOF'
Hook body text
EOF

  [ "$status" -eq 0 ]
  [[ "$output" =~ "Notification user script is set" ]]
  [ -f "$BATS_TEST_TMPDIR/hook.log" ]
  run cat "$BATS_TEST_TMPDIR/hook.log"
  [[ "$output" =~ "HOOK CALLED: [COMPLETED] SnapRAID Job" ]]
}

@test "send_mail: renders SnapRAID Smart block as neutral HTML table" {
  EMAIL_ADDRESS="admin@example.com"

  run send_mail <<'EOF'
### SnapRAID Smart
```
SnapRAID SMART report:
   Temp  Power   Error   FP Size
      C OnDays   Count        TB  Serial  Device    Disk
      0      -       -  SSD  0.0  -  /dev/sda  DATA
     44   1205       2   5% 12.0  ZVT1A9B20012  /dev/sdc  d3
 -----------------------------------------------------------------------
     22   1205       2   5% 12.0                            average
The FP column is the estimated probability (in percentage) that the disk
is going to fail in the next year.
Probability that at least one disk is going to fail in the next year is 0%.
```
EOF

  [ "$status" -eq 0 ]
  [ -f "$MOCK_MAIL_BODY" ]
  run cat "$MOCK_MAIL_BODY"
  [[ "$output" =~ "<table" ]]
  [[ "$output" =~ "Temp (C)" ]]
  [[ "$output" =~ "ZVT1A9B20012" ]]
  [[ "$output" =~ "average" ]]
  [[ "$output" =~ "Probability that at least one disk is going to fail" ]]
  [[ ! "$output" =~ "disk warning" ]]
}

@test "send_mail: renders SnapRAID Status scrub histogram as horizontal bars" {
  EMAIL_ADDRESS="admin@example.com"

  run send_mail <<'EOF'
### SnapRAID Status
```
SnapRAID status report:

100%|                                                      *
    |                                                      *
 50%|                                        *             *
    |                        *               *             *
  0%|________*_______*_______*_______*_______*_______*_____*__
    14      12      10       8       6       4       2     0  days ago

The oldest block was scrubbed 14 days ago, the median 6, the newest 0.
No sync is in progress.
12% of the array is not scrubbed.
```
EOF

  [ "$status" -eq 0 ]
  [ -f "$MOCK_MAIL_BODY" ]
  run cat "$MOCK_MAIL_BODY"
  [[ "$output" =~ "0 days ago" ]]
  [[ "$output" =~ "14 days ago" ]]
  [[ "$output" =~ "width:100%" ]]
  [[ "$output" =~ "12% of the array is not scrubbed." ]]
}

@test "send_mail: falls back to scrollable pre for non-standard smart or status output" {
  EMAIL_ADDRESS="admin@example.com"

  run send_mail <<'EOF'
### SnapRAID Smart
```
SMART not supported on this controller.
```
### SnapRAID Status
```
No sync is in progress.
```
EOF

  [ "$status" -eq 0 ]
  [ -f "$MOCK_MAIL_BODY" ]
  run cat "$MOCK_MAIL_BODY"
  [[ "$output" =~ "overflow-x:auto" ]]
  [[ "$output" =~ "white-space:pre" ]]
  [[ "$output" =~ "SMART not supported on this controller." ]]
  [[ "$output" =~ "No sync is in progress." ]]
}

@test "send_mail: renders SCRUB wait time chart as horizontal bars" {
  EMAIL_ADDRESS="admin@example.com"

  run send_mail <<'EOF'
SCRUB Previous Blocks [Sun Dec 20 13:33:55 CET 2026]
```
Self test...
Scrubbing...
    DATA  2% | *
  parity 80% | ***************************************
    raid  9% | ******
    hash  5% | ***
   sched  1% |
    misc  0% |
             |________________________________________
                        wait time (total, less is better)
SCRUB - Everything OK
```
EOF

  [ "$status" -eq 0 ]
  [ -f "$MOCK_MAIL_BODY" ]
  run cat "$MOCK_MAIL_BODY"
  [[ "$output" =~ "parity" ]]
  [[ "$output" =~ "width:80%" ]]
  [[ "$output" =~ "wait time (total, less is better)" ]]
  [[ "$output" =~ "SCRUB - Everything OK" ]]
}

@test "send_mail: keeps inline backtick code spans inline instead of bordered pre blocks" {
  EMAIL_ADDRESS="admin@example.com"

  run send_mail <<'EOF'
The specified file `/etc/snapraid.conf` does not exist.
EOF

  [ "$status" -eq 0 ]
  [ -f "$MOCK_MAIL_BODY" ]
  run cat "$MOCK_MAIL_BODY"
  [[ "$output" =~ "<code>/etc/snapraid.conf</code>" ]]
  [[ ! "$output" =~ "<pre" ]]
}

@test "send_mail: falls back to plain text body if format_email_html fails" {
  EMAIL_ADDRESS="admin@example.com"
  format_email_html() { return 1; }

  run send_mail <<'EOF'
Fallback plain report body
EOF

  [ "$status" -eq 0 ]
  [[ "$output" =~ "Failed to format email as HTML" ]]
  [ -f "$MOCK_MAIL_BODY" ]
  run cat "$MOCK_MAIL_BODY"
  [[ "$output" =~ "Fallback plain report body" ]]
}
