#!/usr/bin/env bash
########################################################################
#                                                                      #
#   Project page: https://github.com/auanasgheps/snapraid-aio-script   #
#                                                                      #
########################################################################

######################
# One‑time, centralized elevation
######################

# Built-in command check (avoid external 'which')
command_exists() { command -v "$1" >/dev/null 2>&1; }

# One-time elevation
SCRIPT_PATH="$(readlink -f -- "${BASH_SOURCE[0]:-$0}")"

if [ "${EUID:-$(id -u)}" -ne 0 ]; then
  if command_exists sudo; then
    exec sudo -n \
      --preserve-env=LANG \
      -- "$SCRIPT_PATH" "$@"
  else
    echo "Error: root privileges required and 'sudo' not available."
    exit 1
  fi
fi

# Identify the *original* caller safely AFTER elevation
# If SUDO_USER is empty (es. script launched by root), use current user
AIO_CALLER_USER="${SUDO_USER:-$(id -un 2>/dev/null || whoami)}"

######################
#  SCRIPT VARIABLES  #
######################
SNAPSCRIPTVERSION="3.5" #DEV

# find the current path
CURRENT_DIR=$(dirname "${0}")

# Default argument values
CONFIG_FILE="$CURRENT_DIR/script-config.conf"
FORCE_SYNC=false
FORCE_ZERO_CLI=false
BYPASS_SYNC_ERROR=false
DRY_RUN=false

SYNC_MARKER="SYNC -"
SCRUB_MARKER="SCRUB -"

####################
#   MAIN SCRIPT    #
####################

main() {

  # parse commands from arguments
  parse_cmd_arguments "$@"

  # Check if script configuration file has been found, if not send a message
  # to syslog and exit
  if [ ! -f "$CONFIG_FILE" ]; then
    echo "Script configuration file not found! The script cannot be run! Please check and try again!"
    mklog_noconfig "WARN: Script configuration file not found! The script cannot be run! Please check and try again!"
    exit 1
  fi

  # Source config file
  # shellcheck source=/dev/null
  source "$CONFIG_FILE"

  # Ensure TMP_OUTPUT is defined and truncated before any early fatal alerts
  TMP_OUTPUT="${TMP_OUTPUT:-/tmp/snapRAID.out}"
  true >"$TMP_OUTPUT"

  # Validate EMAIL_ADDRESS if set
  if [ -n "${EMAIL_ADDRESS:-}" ] && ! is_valid_email "$EMAIL_ADDRESS"; then
    echo "WARNING: EMAIL_ADDRESS is set but invalid: '$EMAIL_ADDRESS'. Email notifications will be disabled."
    mklog "WARN: EMAIL_ADDRESS is set but invalid. Disabling email notifications."
    EMAIL_ADDRESS=""
  fi

  # check if the config file has the correct version
  if [ "$CONFIG_VERSION" != "$SNAPSCRIPTVERSION" ]; then
    echo "Please update your config file to the latest version. The current file is not compatible with this script!"
    mklog "WARN: Please update your config file to the latest version. The current file is not compatible with this script!"
    SUBJECT="[WARNING] - Configuration Error $EMAIL_SUBJECT_PREFIX"
    NOTIFY_OUTPUT="$SUBJECT"
    notify_warning "fatal"
    exit 1
  fi

  # check if sync has been forced by a command argument
  if [ "$FORCE_SYNC" = true ]; then
    SYNC_WARN_THRESHOLD=0
  fi

  # check if force-zero has been set by a command argument
  if [ "$FORCE_ZERO_CLI" = true ]; then
    FORCE_ZERO=1
  fi

  # Redirect all output to file and screen. Starts a tee process
  output_to_file_screen

  # Check if the script is running as root
  check_root

  # Read SnapRAID version (dpkg-query preferred on Debian/Ubuntu; fallback to binary)
  if command_exists dpkg-query && dpkg-query -W snapraid &>/dev/null 2>&1; then
    SNAPRAIDVERSION="$(dpkg-query -W -f='${Version}' snapraid | cut -d- -f1)"
  else
    SNAPRAIDVERSION="$("$SNAPRAID_BIN" -V 2>/dev/null | sed -e 's/snapraid v\(.*\)by.*/\1/')"
  fi

  # Begin user output

  echo "SnapRAID Script Job started [$(date)]"
  echo "Running SnapRAID version $SNAPRAIDVERSION"
  echo "SnapRAID AIO Script version $SNAPSCRIPTVERSION"
  echo "Using Script configuration file: $CONFIG_FILE"
  echo "----------------------------------------"
  mklog "INFO: ----------------------------------------"
  mklog "INFO: SnapRAID Script Job started"
  mklog "INFO: Running SnapRAID version $SNAPRAIDVERSION"
  mklog "INFO: SnapRAID Script version $SNAPSCRIPTVERSION"
  mklog "INFO: Using configuration file: $CONFIG_FILE"
  echo "## Preprocessing"

  # Check for basic dependencies
  if ! is_dry_run; then
    check_and_install python3-markdown
  fi
  check_and_install bc

  # Initialize notification
  if ! is_dry_run; then
    if [ "$HEALTHCHECKS" -eq 1 ] || [ "$TELEGRAM" -eq 1 ] || [ "$DISCORD" -eq 1 ] || [ "$CHECK_UPDATES" -eq 1 ]; then
      # Check for notification dependencies
      check_and_install curl
      check_and_install jq

      # invoke notification services if configured
      if [ "$HEALTHCHECKS" -eq 1 ]; then
        echo "Healthchecks.io notification is enabled. Notifications sent to $HEALTHCHECKS_URL."
        curl -fsS -m 5 --retry 3 -o /dev/null "$HEALTHCHECKS_URL$HEALTHCHECKS_ID"/start
      fi
      if [ "$TELEGRAM" -eq 1 ]; then
        echo "Telegram notification is enabled."
        TELEGRAM_PAYLOAD=$(jq -cn --arg chat_id "$TELEGRAM_CHAT_ID" --arg text "SnapRAID Script Job started" '{chat_id: $chat_id, text: $text}')
        curl -fsS -m 5 --retry 3 -o /dev/null -X POST \
          -H 'Content-Type: application/json' \
          -d "$TELEGRAM_PAYLOAD" \
          https://api.telegram.org/bot"$TELEGRAM_TOKEN"/sendMessage
      fi
      if [ "$DISCORD" -eq 1 ]; then
        echo "Discord notification is enabled."
        curl -fsS -m 5 --retry 3 -o /dev/null -X POST \
          -H 'Content-Type: application/json' \
          -d '{"content": "SnapRAID Script Job started"}' \
          "$DISCORD_WEBHOOK_URL"
      fi
    fi
    if [ "$APPRISE" -eq 1 ] || [ "$APPRISE_EMAIL" -eq 1 ]; then
      echo "Apprise service notification is enabled."
      if check_and_install_apprise; then
        if [ "$APPRISE" -eq 1 ] && [ "${APPRISE_ON_ERROR_ONLY:-0}" -ne 1 ]; then
          if [ -n "${APPRISE_BIN:-}" ] && [ -x "$APPRISE_BIN" ]; then
            for APPRISE_URL_U in "${APPRISE_URL[@]}"; do
              "$APPRISE_BIN" -b "SnapRAID Script Job started" "$APPRISE_URL_U"
            done
          fi
        fi
      fi
    fi
  fi

  ### Check if SnapRAID is found
  if [ -z "$SNAPRAID_BIN" ]; then
    echo "**ERROR**: SnapRAID binary not found in PATH. Please check if SnapRAID is installed correctly and found in the PATH environment values of your system."
    mklog "WARN: SnapRAID binary not found in PATH. Please check if SnapRAID is installed correctly and found in the PATH environment values of your system."
    SUBJECT="[WARNING] - SnapRAID binary not found in PATH $EMAIL_SUBJECT_PREFIX"
    NOTIFY_OUTPUT="$SUBJECT"
    notify_warning "fatal"
    exit 1
  fi

  ### Check if SnapRAID is already running
  if pgrep -x snapraid >/dev/null; then
    echo "The script has detected SnapRAID is already running. Please check the status of the previous SnapRAID job before running this script again."
    mklog "WARN: The script has detected SnapRAID is already running. Please check the status of the previous SnapRAID job before running this script again."
    SUBJECT="[WARNING] - SnapRAID already running $EMAIL_SUBJECT_PREFIX"
    NOTIFY_OUTPUT="$SUBJECT"
    notify_warning "fatal"
    exit 1
  else
    echo "SnapRAID is not running, proceeding."
    mklog "INFO: SnapRAID is not running, proceeding."
  fi

  if [ "$RETENTION_DAYS" -gt 0 ]; then
    echo "SnapRAID output retention is enabled. Detailed logs will be kept in $SNAPRAID_LOG_DIR for $RETENTION_DAYS days."
  fi

  # check for script updates
  if [ "$CHECK_UPDATES" -eq 1 ] && ! is_dry_run; then
    remote_version=$(curl -fsS -m 5 --retry 3 https://raw.githubusercontent.com/auanasgheps/snapraid-aio-script/master/version)
    if [[ "$(printf '%s\n' "$remote_version" "$SNAPSCRIPTVERSION" | sort -V | tail -n 1)" == "$remote_version" ]] && [[ "$remote_version" != "$SNAPSCRIPTVERSION" ]]; then
      update_message="A newer version ($remote_version) is available! You can find more information by visiting https://github.com/auanasgheps/snapraid-aio-script/releases"
      echo "$update_message"
      mklog "WARN: $update_message"
      INFO_MESSAGE="$update_message"
      INFO_MESSAGE_DISCORD="$update_message"
      notify_snapraid_info
    fi
  fi

  # Check if Snapraid configuration file has been found, if not, notify and exit
  if [ ! -f "$SNAPRAID_CONF" ]; then
    # if running on OMV7, try to find the SnapRAID conf file automatically
    check_omv_version
    if [ "$OMV_VERSION" -ge 7 ]; then
      pick_snapraid_conf_file
    else
      echo "SnapRAID configuration file not found. The script cannot be run! Please check your settings, because the specified file \"$SNAPRAID_CONF\" does not exist."
      mklog "WARN: SnapRAID configuration file not found. The script cannot be run! Please check your settings, because the specified file \"$SNAPRAID_CONF\" does not exist."
      SUBJECT="[WARNING] - SnapRAID configuration file not found!"
      FORMATTED_CONF="\`$SNAPRAID_CONF\`"
      NOTIFY_OUTPUT="$SUBJECT The script cannot be run! Please check your settings, because the specified file $FORMATTED_CONF does not exist."
      notify_warning "fatal"
      exit 1
    fi
  fi

  # Extract SnapRAID info (content and parity files) from the config file
  extract_snapraid_info

  # sanity check first to make sure we can access the content and parity files
  mklog "INFO: Checking SnapRAID disks"
  sanity_check

  # Check if previous sync was completed before running a new sync
  # If the status is ok (exit code 0) the script will proceed, otherwise will stop

  mklog "INFO: Checking SnapRAID Status"
  check_snapraid_status
  if [ $SNAPRAID_STATUS -eq 1 ]; then
    # Stop the script due to warning
    echo "Stopping the script because the previous SnapRAID sync did not complete correctly."
    SUBJECT="[WARNING] - Previous SnapRAID sync did not complete correctly."
    NOTIFY_OUTPUT="$SUBJECT"
    notify_warning "fatal"
    exit 1

  elif [ $SNAPRAID_STATUS -eq 2 ]; then
    # Handle unknown status
    echo "Stopping the script due to unknown SnapRAID status. If this is a new array that has never been synced, run 'snapraid sync' manually first to initialize it. Otherwise, run 'snapraid status' on your host for more information."
    SUBJECT="[WARNING] - SnapRAID unknown status"
    NOTIFY_OUTPUT="$SUBJECT"
    notify_warning "fatal"
    exit 1
  fi

  # pause configured containers
  if ! is_dry_run; then
    if [ "$MANAGE_SERVICES" -eq 1 ]; then
      service_array_setup
      if [ "$DOCKERALLOK" = YES ]; then
        echo
        pause_services
        echo
      fi
    fi
  fi

  # Custom Hook - Before
  if [ "$CUSTOM_HOOK" -eq 1 ] && ! is_dry_run; then
    echo "### Custom Hook [$BEFORE_HOOK_NAME]"
    bash -c "$BEFORE_HOOK_CMD"
  fi

  echo "----------------------------------------"
  echo "## Processing"

  # Fix timestamps
  chk_zero

  # run the snapraid DIFF command
  echo "### SnapRAID DIFF [$(date)]"
  mklog "INFO: SnapRAID DIFF started"
  echo "\`\`\`"
  DIFF_START=$SECONDS
  "$SNAPRAID_BIN" -c "$SNAPRAID_CONF" diff
  close_output_and_wait
  output_to_file_screen
  echo "\`\`\`"
  DIFF_ELAPSED=$((SECONDS - DIFF_START))
  echo "DIFF finished [$((DIFF_ELAPSED / 60))m $((DIFF_ELAPSED % 60))s]"
  mklog "INFO: SnapRAID DIFF finished"
  JOBS_DONE="DIFF"

  # Get number of deleted, updated, and modified files...
  get_counts

  # sanity check to make sure that we were able to get our counts from the
  # output of the DIFF job
  if [ -z "$DEL_COUNT" ] || [ -z "$ADD_COUNT" ] || [ -z "$MOVE_COUNT" ] || [ -z "$COPY_COUNT" ] || [ -z "$UPDATE_COUNT" ]; then
    # failed to get one or more of the count values, lets report to user and
    # exit with error code
    echo "**ERROR** - Failed to get one or more count values. Unable to continue."
    mklog "WARN: Failed to get one or more count values. Unable to continue."
    echo "Exiting script. [$(date)]"
    SUBJECT="[WARNING] - Unable to continue with SYNC/SCRUB job(s). Check DIFF job output. $EMAIL_SUBJECT_PREFIX"
    NOTIFY_OUTPUT="$SUBJECT"
    notify_warning "fatal"
    exit 1
  fi
  if [ ${#IGNORE_PATTERN[@]} -gt 0 ]; then
    echo "Ignore pattern is **enabled**. These counts will not include ignored files, which can be found in the full log."
  fi
  echo "**SUMMARY: Equal [$EQ_COUNT] - Added [$ADD_COUNT] - Deleted [$DEL_COUNT] - Moved [$MOVE_COUNT] - Copied [$COPY_COUNT] - Updated [$UPDATE_COUNT]**"
  mklog "INFO: SUMMARY: Equal [$EQ_COUNT] - Added [$ADD_COUNT] - Deleted [$DEL_COUNT] - Moved [$MOVE_COUNT] - Copied [$COPY_COUNT] - Updated [$UPDATE_COUNT]"

  # check if the conditions to run SYNC are met
  # CHK 1 - if files have changed
  if [ "$DEL_COUNT" -gt 0 ] || [ "$ADD_COUNT" -gt 0 ] || [ "$MOVE_COUNT" -gt 0 ] || [ "$COPY_COUNT" -gt 0 ] || [ "$UPDATE_COUNT" -gt 0 ]; then
    chk_del
    if [ "$CHK_FAIL" -eq 0 ]; then
      chk_updated
    fi
    if [ "$CHK_FAIL" -eq 1 ]; then
      chk_sync_warn
    fi
  else
    # NO, so let's skip SYNC
    echo "No change detected. Not running SYNC job. [$(date)]"
    mklog "INFO: No change detected. Not running SYNC job."
    DO_SYNC=0
  fi

  # Now run sync if conditions are met
  if is_dry_run; then
    if [ "$DO_SYNC" -eq 1 ]; then
      echo "[DRY RUN] SYNC would proceed."
    else
      echo "[DRY RUN] SYNC would be BLOCKED (threshold not met or no changes)."
    fi
    echo "[DRY RUN] Exiting without running SYNC, SCRUB, spindown, or sending notifications."
    exit 0
  fi
  if [ "$DO_SYNC" -eq 1 ]; then
    echo "SYNC is authorized. [$(date)]"
    echo "### SnapRAID SYNC [$(date)]"
    mklog "INFO: SnapRAID SYNC Job started"
    echo "\`\`\`"
    SYNC_START=$SECONDS
    if [ "$PREHASH" -eq 1 ] && [ "$FORCE_ZERO" -eq 1 ]; then
      "$SNAPRAID_BIN" -c "$SNAPRAID_CONF" -h --force-zero -q sync
    elif [ "$PREHASH" -eq 1 ]; then
      "$SNAPRAID_BIN" -c "$SNAPRAID_CONF" -h -q sync
    elif [ "$FORCE_ZERO" -eq 1 ]; then
      "$SNAPRAID_BIN" -c "$SNAPRAID_CONF" --force-zero -q sync
    else
      "$SNAPRAID_BIN" -c "$SNAPRAID_CONF" -q sync
    fi
    SYNC_EXIT=$?
    close_output_and_wait
    output_to_file_screen
    echo "\`\`\`"
    SYNC_ELAPSED=$((SECONDS - SYNC_START))
    echo "SYNC finished [$((SYNC_ELAPSED / 60))m $((SYNC_ELAPSED % 60))s]"
    mklog "INFO: SnapRAID SYNC Job finished"
    JOBS_DONE="$JOBS_DONE + SYNC"
    if [ "$SYNC_EXIT" -eq 0 ]; then
      # insert SYNC marker to 'Everything OK' or 'Nothing to do' string to
      # differentiate it from SCRUB job later (only on clean exit, since
      # PREHASH=1 prints its own 'Everything OK' before the sync pass)
      sed_me "
        s/^Everything OK/${SYNC_MARKER} Everything OK/g;
        s/^Nothing to do/${SYNC_MARKER} Nothing to do/g" "$TMP_OUTPUT"
      # Remove any warning flags if set previously. This is done in this step to
      # take care of scenarios when user has manually synced or restored deleted
      # files and we will have missed it in the checks above.
      if [ -e "$SYNC_WARN_FILE" ]; then
        rm "$SYNC_WARN_FILE"
      fi
    else
      mklog "WARN: SnapRAID SYNC Job exited with non-zero status ($SYNC_EXIT)"
    fi
  fi

  # Moving onto scrub now. Check if user has enabled scrub
  echo "### SnapRAID SCRUB [$(date)]"
  mklog "INFO: SnapRAID SCRUB Job started"
  if [ "$SCRUB_PERCENT" -gt 0 ]; then
    # YES, first let's check if delete threshold has been breached and we have
    # not forced a sync.
    if [ "$CHK_FAIL" -eq 1 ] && [ "$DO_SYNC" -eq 0 ]; then
      # YES, parity is out of sync so let's not run scrub job
      echo "Parity info is out of sync (deleted or changed files threshold has been breached)."
      echo "Not running SCRUB job. [$(date)]"
      mklog "INFO: Parity info is out of sync (deleted or changed files threshold has been breached). Not running SCRUB job."
    else
      # NO, delete threshold has not been breached OR we forced a sync, but we
      # have one last test - let's make sure if sync ran, it completed
      # successfully (by checking for the marker text in the output).
      if [ "$DO_SYNC" -eq 1 ] && ! grep -qE "^${SYNC_MARKER} (Everything OK|Nothing to do)$" "$TMP_OUTPUT"; then
        # Sync ran but did not complete successfully so lets not run scrub to
        # be safe
        echo "**WARNING!** - Check output of SYNC job. Could not detect marker."
        echo "Not running SCRUB job. [$(date)]"
        mklog "WARN: Check output of SYNC job. Could not detect marker. Not running SCRUB job."
      else
        # Everything ok - ready to run the scrub job!
        # The function will check if scrub delayed run is enabled and run scrub
        # based on configured conditions
        chk_scrub_settings
      fi
    fi
  else
    echo "Scrub job is not enabled. "
    echo "Not running SCRUB job. [$(date)]"
    mklog "INFO: Scrub job is not enabled. Not running SCRUB job."
  fi

  echo "----------------------------------------"
  echo "## Postprocessing"

  # Show SnapRAID SMART info and send notification
  if [ "$SMART_LOG" -eq 1 ]; then
    show_snapraid_info "### SnapRAID Smart" "$SNAPRAID_BIN" -c "$SNAPRAID_CONF" smart
    if [ "$SMART_LOG_NOTIFY" -eq 1 ]; then
      notify_snapraid_info
    fi
  fi

  # Show SnapRAID Status information and send notification
  if [ "$SNAP_STATUS" -eq 1 ]; then
    show_snapraid_info "### SnapRAID Status" "$SNAPRAID_BIN" -c "$SNAPRAID_CONF" status
    if [ "$SNAP_STATUS_NOTIFY" -eq 1 ]; then
      notify_snapraid_info
    fi
  fi

  # Custom Hook - After (if executed before drive spin down)
  if [ "$CUSTOM_HOOK" -eq 1 ] && [ "$EXECUTE_BEFORE_SPINDOWN" -eq 1 ]; then
    echo "### Custom Hook - [$AFTER_HOOK_NAME]"
    bash -c "$AFTER_HOOK_CMD"
  fi

  # Spin down disks (Method hd-idle - spins down all rotational devices)
  # NOTE: Uses hd-idle rewrite
  if [ "$SPINDOWN" -eq 1 ]; then
    if ! command_exists smartctl; then
      echo "WARNING: SPINDOWN is enabled but 'smartctl' is not installed. Skipping spindown."
      mklog "WARN: SPINDOWN enabled but smartctl not found. Skipping."
    elif ! command_exists hd-idle; then
      echo "WARNING: SPINDOWN is enabled but 'hd-idle' is not installed. Skipping spindown."
      mklog "WARN: SPINDOWN enabled but hd-idle not found. Skipping."
    else
      for DRIVE in $(lsblk -d -n -o name); do
        if smartctl -i /dev/"$DRIVE" 2>/dev/null | grep -q 'Rotation Rate.*rpm'; then
          echo "spinning down /dev/$DRIVE"
          hd-idle -t /dev/"$DRIVE"
        fi
      done
    fi
  fi

  # Resume Docker containers
  if [ "$SERVICES_STOPPED" -eq 1 ]; then
    echo
    resume_services
    echo
  fi

  # Custom Hook - After
  if [ "$CUSTOM_HOOK" -eq 1 ] && [ "$EXECUTE_BEFORE_SPINDOWN" -ne 1 ]; then
    echo "### Custom Hook - [$AFTER_HOOK_NAME]"
    bash -c "$AFTER_HOOK_CMD"
  fi

  echo "All jobs ended. [$(date)]"
  mklog "INFO: Snapraid: all jobs ended."

  # all jobs done
  # check snapraid output and build the message output
  # if notification services are enabled, messages will be sent now
  prepare_output
  ELAPSED="$((SECONDS / 3600))hrs $(((SECONDS / 60) % 60))min $((SECONDS % 60))sec"
  echo "----------------------------------------"
  echo "## Total time elapsed for SnapRAID: $ELAPSED"
  mklog "INFO: Total time elapsed for SnapRAID: $ELAPSED"
  # Prepend subject header safely when sending email/hook or retaining logs
  if [ -n "$EMAIL_ADDRESS" ] || [ -x "$HOOK_NOTIFICATION" ] || [ "$APPRISE_EMAIL" -eq 1 ] || [ "$RETENTION_DAYS" -gt 0 ]; then
    close_output_and_wait
    local tmp_header_file="${TMP_OUTPUT}.header.$$"
    {
      printf '##%s \n' "$SUBJECT"
      cat "$TMP_OUTPUT"
    } >"$tmp_header_file" && mv -f "$tmp_header_file" "$TMP_OUTPUT" || rm -f "$tmp_header_file"
    output_to_file_screen
  fi

  # if email or hook service are enabled, will be sent now
  if [ -n "$EMAIL_ADDRESS" ] || [ -x "$HOOK_NOTIFICATION" ] || [ "$APPRISE_EMAIL" -eq 1 ]; then
    # send long mail if verbosity is set to 1
    if [ "$VERBOSITY" -eq 1 ]; then
      send_mail <"$TMP_OUTPUT"
    else
      # or send a short mail
      trim_log <"$TMP_OUTPUT" | send_mail
    fi
  fi

  # Save and rotate logs if enabled
  if [ "$RETENTION_DAYS" -gt 0 ]; then
    mkdir -p "$SNAPRAID_LOG_DIR"
    find "$SNAPRAID_LOG_DIR" -maxdepth 1 -name 'SnapRAID-*' -mtime +"$RETENTION_DAYS" -delete # delete old logs
    cp "$TMP_OUTPUT" "$SNAPRAID_LOG_DIR"/SnapRAID-"$(date +"%Y_%m_%d-%H%M")".txt
  fi

  # exit with success, letting the trap handle cleanup of file descriptors
  exit 0
}

#######################
# FUNCTIONS & METHODS #
#######################

sanity_check() {
  echo "Checking if all parity and content files are present..."
  mklog "INFO: Checking if all parity and content files are present..."
  if [ ${#PARITY_FILES[@]} -eq 0 ]; then
    echo "[$(date)] ERROR - No parity files found in SnapRAID configuration!"
    echo "ERROR - No parity files found in SnapRAID configuration!" >>"$TMP_OUTPUT"
    mklog "WARN: No parity files found in SnapRAID configuration!"
    SUBJECT="[WARNING] - No parity files configured! $EMAIL_SUBJECT_PREFIX"
    NOTIFY_OUTPUT="$SUBJECT"
    notify_warning "fatal"
    exit 1
  fi
  for i in "${PARITY_FILES[@]}"; do
    if [ ! -e "$i" ]; then
      echo "[$(date)] ERROR - Parity file ($i) not found!"
      echo "ERROR - Parity file ($i) not found!" >>"$TMP_OUTPUT"
      echo "**ERROR**: File not found. If this is a new array that has never been synced, run 'snapraid sync' manually first to initialize it. Otherwise, check the status of your disks."
      mklog "WARN: Parity file ($i) not found!"
      mklog "WARN: File not found. If this is a new array, run 'snapraid sync' manually first to initialize it."

      # Add a topline to email body
      SUBJECT="[WARNING] - Parity file ($i) not found! $EMAIL_SUBJECT_PREFIX"
      NOTIFY_OUTPUT="$SUBJECT"
      notify_warning "fatal"
      exit 1
    fi
  done
  echo "All parity files found."
  mklog "INFO: All parity files found."

  if [ ${#CONTENT_FILES[@]} -eq 0 ]; then
    echo "[$(date)] ERROR - No content files found in SnapRAID configuration!"
    echo "ERROR - No content files found in SnapRAID configuration!" >>"$TMP_OUTPUT"
    mklog "WARN: No content files found in SnapRAID configuration!"
    SUBJECT="[WARNING] - No content files configured! $EMAIL_SUBJECT_PREFIX"
    NOTIFY_OUTPUT="$SUBJECT"
    notify_warning "fatal"
    exit 1
  fi
  for i in "${CONTENT_FILES[@]}"; do
    if [ ! -e "$i" ]; then
      echo "[$(date)] ERROR - Content file ($i) not found!"
      echo "ERROR - Content file ($i) not found!" >>"$TMP_OUTPUT"
      echo "**ERROR**: File not found. If this is a new array that has never been synced, run 'snapraid sync' manually first to initialize it. Otherwise, check the status of your disks."
      mklog "WARN: Content file ($i) not found!"
      mklog "WARN: File not found. If this is a new array, run 'snapraid sync' manually first to initialize it."

      # Add a topline to email body
      SUBJECT="[WARNING] - Content file ($i) not found! $EMAIL_SUBJECT_PREFIX"
      NOTIFY_OUTPUT="$SUBJECT"
      notify_warning "fatal"
      exit 1
    fi
  done
  echo "All content files found."
  mklog "INFO: All content files found."
}

get_counts() {
  EQ_COUNT=$(LC_ALL=C grep -a -wE '^ *[0-9]+ equal' "$TMP_OUTPUT" | tail -n 1 | sed 's/^ *//g' | cut -d ' ' -f1)
  if [ ${#IGNORE_PATTERN[@]} -gt 0 ]; then
    ADD_COUNT=$(count_actions_with_ignore add)
    UPDATE_COUNT=$(count_actions_with_ignore update)
    DEL_COUNT=$(count_actions_with_ignore remove)
    MOVE_COUNT=$(count_actions_with_ignore move)
  else
    ADD_COUNT=$(LC_ALL=C grep -a -c -E '^add .+$' "$TMP_OUTPUT")
    UPDATE_COUNT=$(LC_ALL=C grep -a -c -E '^update .+$' "$TMP_OUTPUT")
    DEL_COUNT=$(LC_ALL=C grep -a -c -E '^remove .+$' "$TMP_OUTPUT")
    MOVE_COUNT=$(LC_ALL=C grep -a -c -E '^move .+$' "$TMP_OUTPUT")
  fi
  COPY_COUNT=$(LC_ALL=C grep -a -wE '^ *[0-9]+ copied' "$TMP_OUTPUT" | tail -n 1 | sed 's/^ *//g' | cut -d ' ' -f1)
  # REST_COUNT=$(grep -wE '^ *[0-9]+ restored' $TMP_OUTPUT | sed 's/^ *//g' | cut -d ' ' -f1)
}

count_actions_with_ignore() {
  local action=$1
  local count=0

  while read -r act path; do
    [[ $act == "$action" ]] || continue

    # check ignore globs
    for glob in "${IGNORE_PATTERN[@]}"; do
      # shellcheck disable=SC2053 # glob matching is wanted here
      [[ $path == $glob ]] && continue 2
    done

    ((count++))
  done <"$TMP_OUTPUT"

  echo "$count"
}

sed_me() {
  # Close the open output stream and wait for tee to flush before sed -i
  # replaces the file inode, then reopen output redirection.
  close_output_and_wait
  sed -i "$1" "$2"
  output_to_file_screen
}

chk_del() {
  if [ "$DEL_COUNT" -eq 0 ]; then
    echo "There are no deleted files, that's fine."
    DO_SYNC=1
  elif [ "$DEL_COUNT" -lt "$DEL_THRESHOLD" ]; then
    echo "There are deleted files. The number of deleted files ($DEL_COUNT) is below the threshold of ($DEL_THRESHOLD)."
    DO_SYNC=1
  # check if ADD_DEL_THRESHOLD is greater than zero before attempting to use it
  elif [ "$(echo "$ADD_DEL_THRESHOLD > 0" | bc -l)" -eq 1 ]; then
    ADD_DEL_RATIO=$(echo "scale=2; $ADD_COUNT / $DEL_COUNT" | bc)
    if [ "$(echo "$ADD_DEL_RATIO >= $ADD_DEL_THRESHOLD" | bc -l)" -eq 1 ]; then
      echo "There are deleted files. The number of deleted files ($DEL_COUNT) is above the threshold of ($DEL_THRESHOLD)"
      echo "but the add/delete ratio of ($ADD_DEL_RATIO) is above the threshold of ($ADD_DEL_THRESHOLD), sync will proceed."
      DO_SYNC=1
    else
      echo "**WARNING!** Deleted files ($DEL_COUNT) reached/exceeded threshold ($DEL_THRESHOLD) and add/delete threshold ($ADD_DEL_THRESHOLD) was not met."
      mklog "WARN: Deleted files ($DEL_COUNT) reached/exceeded threshold ($DEL_THRESHOLD) and add/delete threshold ($ADD_DEL_THRESHOLD) was not met."
      CHK_FAIL=1
    fi
  else
    if [ "$RETENTION_DAYS" -gt 0 ]; then
      echo "**WARNING!** Deleted files ($DEL_COUNT) reached/exceeded threshold ($DEL_THRESHOLD)."
      echo "For more information, please check the DIFF output saved in $SNAPRAID_LOG_DIR."
      mklog "WARN: Deleted files ($DEL_COUNT) reached/exceeded threshold ($DEL_THRESHOLD)."
      CHK_FAIL=1
    else
      echo "**WARNING!** Deleted files ($DEL_COUNT) reached/exceeded threshold ($DEL_THRESHOLD)."
      mklog "WARN: Deleted files ($DEL_COUNT) reached/exceeded threshold ($DEL_THRESHOLD)."
      CHK_FAIL=1
    fi
  fi
}

chk_updated() {
  if [ "$UPDATE_COUNT" -eq 0 ]; then
    echo "There are no updated files, that's fine."
    DO_SYNC=1
  elif [ "$UPDATE_COUNT" -lt "$UP_THRESHOLD" ]; then
    echo "There are updated files. The number of updated files ($UPDATE_COUNT) is below the threshold of ($UP_THRESHOLD)."
    DO_SYNC=1
  else
    if [ "$RETENTION_DAYS" -gt 0 ]; then
      echo "**WARNING!** Updated files ($UPDATE_COUNT) reached/exceeded threshold ($UP_THRESHOLD)."
      echo "For more information, please check the DIFF output saved in $SNAPRAID_LOG_DIR."
      mklog "WARN: Updated files ($UPDATE_COUNT) reached/exceeded threshold ($UP_THRESHOLD)."
      CHK_FAIL=1
    else
      echo "**WARNING!** Updated files ($UPDATE_COUNT) reached/exceeded threshold ($UP_THRESHOLD)."
      mklog "WARN: Updated files ($UPDATE_COUNT) reached/exceeded threshold ($UP_THRESHOLD)."
      CHK_FAIL=1
    fi
  fi
}

chk_sync_warn() {
  if [ "$SYNC_WARN_THRESHOLD" -gt -1 ]; then
    if [ "$SYNC_WARN_THRESHOLD" -eq 0 ]; then
      echo "Forced sync is enabled."
      mklog "INFO: Forced sync is enabled."
    else
      echo "Sync after threshold warning(s) is enabled."
      mklog "INFO: Sync after threshold warning(s) is enabled."
    fi

    local sync_warn_count
    sync_warn_count=$(sed '/^[0-9]*$/!d' "$SYNC_WARN_FILE" 2>/dev/null)
    # zero if file does not exist or did not contain a number
    : "${sync_warn_count:=0}"

    if [ "$sync_warn_count" -ge "$SYNC_WARN_THRESHOLD" ]; then
      # Force a sync. If the warn count is zero it means the sync was already
      # forced, do not output a dumb message and continue with the sync job.
      if [ "$sync_warn_count" -eq 0 ]; then
        DO_SYNC=1
      else
        # If there is at least one warn count, output a message and force a
        # sync job. Do not need to remove warning marker here as it is
        # automatically removed when the sync job is run by this script
        echo "Number of threshold warning(s) ($sync_warn_count) has reached/exceeded threshold ($SYNC_WARN_THRESHOLD). Forcing a SYNC job to run."
        mklog "INFO: Number of threshold warning(s) ($sync_warn_count) has reached/exceeded threshold ($SYNC_WARN_THRESHOLD). Forcing a SYNC job to run."
        DO_SYNC=1
      fi
    else
      # NO, so let's increment the warning count and skip the sync job
      ((sync_warn_count += 1))
      if ! is_dry_run; then
        echo "$sync_warn_count" >"$SYNC_WARN_FILE"
      fi
      if [ "$sync_warn_count" == "$SYNC_WARN_THRESHOLD" ]; then
        echo "This is the **last** warning left. **NOT** proceeding with SYNC job. [$(date)]"
        mklog "INFO: This is the **last** warning left. **NOT** proceeding with SYNC job. [$(date)]"
        DO_SYNC=0
      else
        echo "$((SYNC_WARN_THRESHOLD - sync_warn_count)) threshold warning(s) until the next forced sync. **NOT** proceeding with SYNC job. [$(date)]"
        mklog "INFO: $((SYNC_WARN_THRESHOLD - sync_warn_count)) threshold warning(s) until the next forced sync. **NOT** proceeding with SYNC job."
        DO_SYNC=0
      fi
    fi
  else
    # NO, so let's skip SYNC
    if [ "$RETENTION_DAYS" -gt 0 ]; then
      echo "Forced sync is not enabled. **NOT** proceeding with SYNC job. [$(date)]"
      mklog "INFO: Forced sync is not enabled. **NOT** proceeding with SYNC job."
      DO_SYNC=0
    else
      echo "Forced sync is not enabled. Check $TMP_OUTPUT for details. **NOT** proceeding with SYNC job. [$(date)]"
      mklog "INFO: Forced sync is not enabled. Check $TMP_OUTPUT for details. **NOT** proceeding with SYNC job."
      DO_SYNC=0
    fi
  fi
}

chk_zero() {
  echo "### SnapRAID TOUCH [$(date)]"
  echo "Checking for zero sub-second files..."
  TIMESTATUS=$($SNAPRAID_BIN -c "$SNAPRAID_CONF" status | grep -E 'You have [1-9][0-9]* files with( a)? zero sub-second timestamp\.' | sed 's/^You have/Found/g')
  if [ -n "$TIMESTATUS" ]; then
    echo "$TIMESTATUS"
    echo "Running TOUCH job to timestamp. [$(date)]"
    echo "\`\`\`"
    TOUCH_START=$SECONDS
    "$SNAPRAID_BIN" -c "$SNAPRAID_CONF" touch
    close_output_and_wait
    output_to_file_screen
    echo "\`\`\`"
    TOUCH_ELAPSED=$((SECONDS - TOUCH_START))
    echo "TOUCH finished [$((TOUCH_ELAPSED / 60))m $((TOUCH_ELAPSED % 60))s]"
  else
    echo "No zero sub-second timestamp file found."
    echo "TOUCH finished [skipped]"
  fi
}

chk_scrub_settings() {
  if [ "$SCRUB_DELAYED_RUN" -gt 0 ]; then
    echo "Delayed scrub is enabled."
    mklog "INFO: Delayed scrub is enabled.."
  fi

  local scrub_count
  scrub_count=$(sed '/^[0-9]*$/!d' "$SCRUB_COUNT_FILE" 2>/dev/null)
  # zero if file does not exist or did not contain a number
  : "${scrub_count:=0}"

  if [ "$scrub_count" -ge "$SCRUB_DELAYED_RUN" ]; then
    # Run a scrub job. if the warn count is zero it means the scrub was already
    # forced, do not output a dumb message and continue with the scrub job.
    if [ "$scrub_count" -eq 0 ]; then
      echo
      run_scrub
    else
      # if there is at least one warn count, output a message and force a scrub
      # job. Do not need to remove warning marker here as it is automatically
      # removed when the scrub job is run by this script
      echo "Number of delayed runs has reached/exceeded threshold ($SCRUB_DELAYED_RUN). A SCRUB job will run."
      mklog "INFO: Number of delayed runs has reached/exceeded threshold ($SCRUB_DELAYED_RUN). A SCRUB job will run."
      echo
      run_scrub
    fi
  else
    # NO, so let's increment the warning count and skip the scrub job
    ((scrub_count += 1))
    echo "$scrub_count" >"$SCRUB_COUNT_FILE"
    if [ "$scrub_count" == "$SCRUB_DELAYED_RUN" ]; then
      echo "This is the **last** run left before running scrub job next time. [$(date)]"
      mklog "INFO: This is the **last** run left before running scrub job next time. [$(date)]"
    else
      echo "$((SCRUB_DELAYED_RUN - scrub_count)) runs until the next scrub. **NOT** proceeding with SCRUB job. [$(date)]"
      mklog "INFO: $((SCRUB_DELAYED_RUN - scrub_count)) runs until the next scrub. **NOT** proceeding with SCRUB job. [$(date)]"
    fi
  fi
}

run_scrub() {
  SCRUB_START=$SECONDS
  SCRUB_NEW_EXIT=0
  if [ "$SCRUB_NEW" -eq 1 ]; then
    echo "SCRUB New Blocks [$(date)]"
    echo "\`\`\`"
    "$SNAPRAID_BIN" -c "$SNAPRAID_CONF" -p new -q scrub
    SCRUB_NEW_EXIT=$?
    close_output_and_wait
    output_to_file_screen
    echo "\`\`\`"
  fi
  echo "SCRUB Previous Blocks [$(date)]"
  echo "\`\`\`"
  "$SNAPRAID_BIN" -c "$SNAPRAID_CONF" -p "$SCRUB_PERCENT" -o "$SCRUB_AGE" -q scrub
  SCRUB_EXIT=$?
  close_output_and_wait
  output_to_file_screen
  echo "\`\`\`"
  SCRUB_ELAPSED=$((SECONDS - SCRUB_START))
  echo "SCRUB finished [$((SCRUB_ELAPSED / 60))m $((SCRUB_ELAPSED % 60))s]"
  mklog "INFO: SnapRAID SCRUB Job(s) finished"
  JOBS_DONE="$JOBS_DONE + SCRUB"
  if [ "$SCRUB_NEW_EXIT" -eq 0 ] && [ "$SCRUB_EXIT" -eq 0 ]; then
    # insert SCRUB marker to 'Everything OK' or 'Nothing to do' string to
    # differentiate it from SYNC job above (only when all scrub passes exit 0)
    sed_me "
      s/^Everything OK/${SCRUB_MARKER} Everything OK/g;
      s/^Nothing to do/${SCRUB_MARKER} Nothing to do/g" "$TMP_OUTPUT"
    # Remove the warning flag if set previously. This is done now to
    # take care of scenarios when user has manually synced or restored
    # deleted files and we will have missed it in the checks above.
    if [ -e "$SCRUB_COUNT_FILE" ]; then
      rm "$SCRUB_COUNT_FILE"
    fi
  else
    mklog "WARN: SnapRAID SCRUB Job(s) exited with non-zero status (new=$SCRUB_NEW_EXIT, main=$SCRUB_EXIT)"
  fi
}

service_array_setup() {
  # check if container names are set correctly
  if [ -z "$SERVICES" ] && [ -z "$DOCKER_HOST_SERVICES" ]; then
    echo "Please configure Containers. Unable to manage containers."
    ARRAY_VALIDATED=NO
  else
    echo "Docker containers management is enabled."
    ARRAY_VALIDATED=YES
  fi

  # check what docker mode is set
  if [ "$DOCKER_MODE" = 1 ]; then
    DOCKER_CMD1=pause
    DOCKER_CMD1_LOG="Pausing"
    DOCKER_CMD2=unpause
    DOCKER_CMD2_LOG="Unpausing"
    DOCKERCMD_VALIDATED=YES
  elif [ "$DOCKER_MODE" = 2 ]; then
    DOCKER_CMD1=stop
    DOCKER_CMD1_LOG="Stopping"
    DOCKER_CMD2=start
    DOCKER_CMD2_LOG="Starting"
    DOCKERCMD_VALIDATED=YES
  else
    echo "Please check your command configuration. Unable to manage containers."
    DOCKERCMD_VALIDATED=NO
  fi

  # validate docker configuration
  if [ "$ARRAY_VALIDATED" = YES ] && [ "$DOCKERCMD_VALIDATED" = YES ]; then
    DOCKERALLOK=YES
  else
    DOCKERALLOK=NO
  fi
}

pause_services() {
  echo "### $DOCKER_CMD1_LOG Containers [$(date)]"
  if [ "$DOCKER_LOCAL" -eq 1 ]; then
    SERVICES_STOPPED=1
    echo "$DOCKER_CMD1_LOG Local Container(s)"
    docker $DOCKER_CMD1 $SERVICES
  fi
  if [ "$DOCKER_REMOTE" -eq 1 ]; then
    SERVICES_STOPPED=1
    IFS=':, '
    for ((i = 0; i < "${#DOCKER_HOST_SERVICES[@]}"; i++)); do
      # delete previous array/list (this is crucial!)
      unset tmpArray
      read -r -a tmpArray <<<"${DOCKER_HOST_SERVICES[i]}"
      REMOTE_HOST="${tmpArray[0]}"
      REMOTE_SERVICES=""
      for ((j = 1; j < "${#tmpArray[@]}"; j++)); do
        REMOTE_SERVICES="$REMOTE_SERVICES${tmpArray[j]} "
      done
      echo "$DOCKER_CMD1_LOG Container(s) on $REMOTE_HOST"
      ssh "$DOCKER_USER"@"$REMOTE_HOST" docker "$DOCKER_CMD1" "$REMOTE_SERVICES"
      sleep "$DOCKER_DELAY"
    done
    unset IFS
  fi
  SERVICES_STOPPED=1
}

resume_services() {
  if [ "$SERVICES_STOPPED" -eq 1 ]; then
    echo "### $DOCKER_CMD2_LOG Containers [$(date)]"
    if [ "$DOCKER_LOCAL" -eq 1 ]; then
      echo "$DOCKER_CMD2_LOG Local Container(s)"
      docker $DOCKER_CMD2 $SERVICES
    fi
    if [ "$DOCKER_REMOTE" -eq 1 ]; then
      IFS=':, '
      for ((i = 0; i < "${#DOCKER_HOST_SERVICES[@]}"; i++)); do
        # delete previous array/list (this is crucial!)
        unset tmpArray
        read -r -a tmpArray <<<"${DOCKER_HOST_SERVICES[i]}"
        REMOTE_HOST="${tmpArray[0]}"
        REMOTE_SERVICES=""
        for ((j = 1; j < "${#tmpArray[@]}"; j++)); do
          REMOTE_SERVICES="$REMOTE_SERVICES${tmpArray[j]} "
        done
        echo "$DOCKER_CMD2_LOG Container(s) on $REMOTE_HOST"
        ssh "$DOCKER_USER"@"$REMOTE_HOST" docker "$DOCKER_CMD2" "$REMOTE_SERVICES"
        sleep "$DOCKER_DELAY"
      done
      unset IFS
    fi
    SERVICES_STOPPED=0
  fi
}

clean_desc() {
  [[ $- == *i* ]] && exec &>/dev/tty
}

final_cleanup() {
  local exit_code=$?
  trap - EXIT
  if [ "${MANAGE_SERVICES:-0}" -eq 1 ]; then
    resume_services
  fi
  clean_desc
  exit "$exit_code"
}

prepare_output() {
  # severe warning first
  if [ -z "${JOBS_DONE##*"SYNC"*}" ] && ! grep -qE "^${SYNC_MARKER} (Everything OK|Nothing to do)$" "$TMP_OUTPUT"; then
    # Sync ran but did not complete successfully so lets warn the user
    SUBJECT="[SEVERE WARNING] SYNC job ran but did not complete successfully $EMAIL_SUBJECT_PREFIX"
    NOTIFY_OUTPUT="$SUBJECT
This is a severe warning, check your logs immediately."
    notify_warning
  elif [ -z "${JOBS_DONE##*"SCRUB"*}" ] && ! grep -qE "^${SCRUB_MARKER} (Everything OK|Nothing to do)$" "$TMP_OUTPUT"; then
    # Scrub ran but did not complete successfully so lets warn the user
    SUBJECT="[SEVERE WARNING] SCRUB job ran but did not complete successfully $EMAIL_SUBJECT_PREFIX"
    NOTIFY_OUTPUT="$SUBJECT

This is a severe warning, check your logs immediately.
SUMMARY: Equal [$EQ_COUNT] - Added [$ADD_COUNT] - Deleted [$DEL_COUNT] - Moved [$MOVE_COUNT] - Copied [$COPY_COUNT] - Updated [$UPDATE_COUNT]"
    notify_warning

    # minor warnings, less critical
  elif [ "$CHK_FAIL" -eq 1 ]; then
    if [ "$DEL_COUNT" -gt 0 ] && [ "$DEL_COUNT" -ge "$DEL_THRESHOLD" ] && [ "$DO_SYNC" -eq 0 ]; then
      if [ "$(echo "$ADD_DEL_THRESHOLD == 0" | bc -l)" -eq 1 ]; then
        MSG="Deleted files ($DEL_COUNT) / ($DEL_THRESHOLD) violation"
      elif [ -n "${ADD_DEL_RATIO:-}" ] && [ "$(echo "$ADD_DEL_RATIO < $ADD_DEL_THRESHOLD" | bc -l)" -eq 1 ]; then
        MSG="Multiple violations - Deleted files ($DEL_COUNT) / ($DEL_THRESHOLD) and add/delete ratio ($ADD_DEL_RATIO) / ($ADD_DEL_THRESHOLD)"
      fi
    fi

    if [ "$DEL_COUNT" -gt 0 ] && [ "$DEL_COUNT" -ge "$DEL_THRESHOLD" ] && [ "$DO_SYNC" -eq 1 ]; then
      if [ "$(echo "$ADD_DEL_THRESHOLD == 0" | bc -l)" -eq 1 ]; then
        MSG="Forced sync with deleted files ($DEL_COUNT) / ($DEL_THRESHOLD) violation"
      elif [ -n "${ADD_DEL_RATIO:-}" ] && [ "$(echo "$ADD_DEL_RATIO < $ADD_DEL_THRESHOLD" | bc -l)" -eq 1 ]; then
        MSG="Sync forced with multiple violations - Deleted files ($DEL_COUNT) / ($DEL_THRESHOLD) and add/delete ratio ($ADD_DEL_RATIO) / ($ADD_DEL_THRESHOLD)"
      fi
    fi

    if [ "$UPDATE_COUNT" -gt 0 ] && [ "$UPDATE_COUNT" -ge "$UP_THRESHOLD" ] && [ "$DO_SYNC" -eq 0 ]; then
      MSG="Changed files ($UPDATE_COUNT) / ($UP_THRESHOLD) violation"
    fi

    if [ "$UPDATE_COUNT" -gt 0 ] && [ "$UPDATE_COUNT" -ge "$UP_THRESHOLD" ] && [ "$DO_SYNC" -eq 1 ]; then
      MSG="Forced sync with changed files ($UPDATE_COUNT) / ($UP_THRESHOLD) violation"
    fi

    if [ "$DEL_COUNT" -gt 0 ] && [ "$DEL_COUNT" -ge "$DEL_THRESHOLD" ] && [ "$UPDATE_COUNT" -gt 0 ] && [ "$UPDATE_COUNT" -ge "$UP_THRESHOLD" ] && [ "$DO_SYNC" -eq 0 ]; then
      if [ "$(echo "$ADD_DEL_THRESHOLD == 0" | bc -l)" -eq 1 ]; then
        MSG="Multiple violations - Deleted files ($DEL_COUNT) / ($DEL_THRESHOLD) and changed files ($UPDATE_COUNT) / ($UP_THRESHOLD)"
      elif [ -n "${ADD_DEL_RATIO:-}" ] && [ "$(echo "$ADD_DEL_RATIO < $ADD_DEL_THRESHOLD" | bc -l)" -eq 1 ]; then
        MSG="Multiple violations - Deleted files ($DEL_COUNT) / ($DEL_THRESHOLD), add/delete ratio ($ADD_DEL_RATIO) / ($ADD_DEL_THRESHOLD), and changed files ($UPDATE_COUNT) / ($UP_THRESHOLD)"
      fi
    fi

    if [ "$DEL_COUNT" -gt 0 ] && [ "$DEL_COUNT" -ge "$DEL_THRESHOLD" ] && [ "$UPDATE_COUNT" -gt 0 ] && [ "$UPDATE_COUNT" -ge "$UP_THRESHOLD" ] && [ "$DO_SYNC" -eq 1 ]; then
      if [ "$(echo "$ADD_DEL_THRESHOLD == 0" | bc -l)" -eq 1 ]; then
        MSG="Sync forced with multiple violations - Deleted files ($DEL_COUNT) / ($DEL_THRESHOLD) and changed files ($UPDATE_COUNT) / ($UP_THRESHOLD)"
      elif [ -n "${ADD_DEL_RATIO:-}" ] && [ "$(echo "$ADD_DEL_RATIO < $ADD_DEL_THRESHOLD" | bc -l)" -eq 1 ]; then
        MSG="Sync forced with multiple violations - Deleted files ($DEL_COUNT) / ($DEL_THRESHOLD), add/delete ratio ($ADD_DEL_RATIO) / ($ADD_DEL_THRESHOLD), and changed files ($UPDATE_COUNT) / ($UP_THRESHOLD)"
      fi
    fi
    SUBJECT="[WARNING] $MSG $EMAIL_SUBJECT_PREFIX"
    NOTIFY_OUTPUT="$SUBJECT"
    notify_warning
    # else a good run, no warnings
  else
    SUBJECT="[COMPLETED] $JOBS_DONE Jobs $EMAIL_SUBJECT_PREFIX"
    NOTIFY_OUTPUT="$SUBJECT
SUMMARY: Equal [$EQ_COUNT] - Added [$ADD_COUNT] - Deleted [$DEL_COUNT] - Moved [$MOVE_COUNT] - Copied [$COPY_COUNT] - Updated [$UPDATE_COUNT]"
    notify_success
  fi
}

### Notify functions

notify_success() {
  if [ "$HEALTHCHECKS" -eq 1 ]; then
    curl -fsS -m 5 --retry 3 -o /dev/null "$HEALTHCHECKS_URL$HEALTHCHECKS_ID"/0 --data-raw "$NOTIFY_OUTPUT"
  fi
  if [ "$TELEGRAM" -eq 1 ]; then
    local telegram_payload
    telegram_payload=$(jq -cn --arg chat_id "$TELEGRAM_CHAT_ID" --arg text "$NOTIFY_OUTPUT" '{chat_id: $chat_id, text: $text}')
    curl -fsS -m 5 --retry 3 -o /dev/null -X POST \
      -H 'Content-Type: application/json' \
      -d "$telegram_payload" \
      https://api.telegram.org/bot"$TELEGRAM_TOKEN"/sendMessage
  fi
  if [ "$DISCORD" -eq 1 ]; then
    DISCORD_SUBJECT=$(echo "$NOTIFY_OUTPUT" | jq -Rs | cut -c 2- | rev | cut -c 2- | rev)
    curl -fsS -m 5 --retry 3 -o /dev/null -X POST \
      -H 'Content-Type: application/json' \
      -d '{"content": "'"$DISCORD_SUBJECT"'"}' \
      "$DISCORD_WEBHOOK_URL"
  fi

  if [ "$APPRISE" -eq 1 ] && [ "${APPRISE_ON_ERROR_ONLY:-0}" -ne 1 ]; then
    echo "Sending notification using Apprise service(s)."

    if [ -z "${APPRISE_BIN:-}" ] || [ ! -x "$APPRISE_BIN" ]; then
      echo "Error: Apprise binary not found or not executable. Notification could not be sent."
      mklog "ERROR: Apprise binary not found or not executable. Notification could not be sent."
    else
      # Convert new line commands "\n" in true new lines
      APPRISE_BODY="${NOTIFY_OUTPUT//\\n/$'\n'}"

      for APPRISE_URL_U in "${APPRISE_URL[@]}"; do
        "$APPRISE_BIN" -t "SnapRAID on $(hostname)" -b "$APPRISE_BODY" "$APPRISE_URL_U"
      done
    fi
  fi

  if [ "$APPRISE_EMAIL" -eq 1 ]; then
    APPRISE_EMAIL_ATTACH_DO=0
  fi

  mklog "INFO: $SUBJECT"
}

notify_warning() {
  local MODE="${1:-nonfatal}" # default to nonfatal if not specified

  if [ "$HEALTHCHECKS" -eq 1 ]; then
    curl -fsS -m 5 --retry 3 -o /dev/null "$HEALTHCHECKS_URL$HEALTHCHECKS_ID"/fail --data-raw "$NOTIFY_OUTPUT"
  fi

  if [ "$TELEGRAM" -eq 1 ]; then
    local telegram_payload
    telegram_payload=$(jq -cn --arg chat_id "$TELEGRAM_CHAT_ID" --arg text "$NOTIFY_OUTPUT" '{chat_id: $chat_id, text: $text}')
    curl -fsS -m 5 --retry 3 -o /dev/null -X POST \
      -H 'Content-Type: application/json' \
      -d "$telegram_payload" \
      https://api.telegram.org/bot"$TELEGRAM_TOKEN"/sendMessage
  fi

  if [ "$DISCORD" -eq 1 ]; then
    DISCORD_SUBJECT=$(echo "$NOTIFY_OUTPUT" | jq -Rs | cut -c 2- | rev | cut -c 2- | rev)
    curl -fsS -m 5 --retry 3 -o /dev/null -X POST \
      -H 'Content-Type: application/json' \
      -d '{"content": "'"$DISCORD_SUBJECT"'"}' \
      "$DISCORD_WEBHOOK_URL"
  fi

  # Fast-path Apprise discovery if notify_warning is called before init
  if { [ "$APPRISE" -eq 1 ] || [ "$APPRISE_EMAIL" -eq 1 ]; } && [ -z "${APPRISE_BIN:-}" ]; then
    local caller_home=""
    if [ -n "${AIO_CALLER_USER:-}" ]; then
      caller_home="$(user_home "$AIO_CALLER_USER" 2>/dev/null || true)"
    fi
    if command_exists apprise; then
      APPRISE_BIN="$(command -v apprise)"
    elif [ -x "/usr/local/bin/apprise" ]; then
      APPRISE_BIN="/usr/local/bin/apprise"
    elif [ -x "/usr/bin/apprise" ]; then
      APPRISE_BIN="/usr/bin/apprise"
    elif [ -n "$caller_home" ] && [ -x "$caller_home/.local/bin/apprise" ]; then
      APPRISE_BIN="$caller_home/.local/bin/apprise"
    elif [ -x "${HOME:-/root}/.local/bin/apprise" ]; then
      APPRISE_BIN="${HOME:-/root}/.local/bin/apprise"
    fi
  fi

  if [ "$APPRISE" -eq 1 ]; then
    echo "Sending notification using Apprise service(s)."

    if [ -z "${APPRISE_BIN:-}" ] || [ ! -x "$APPRISE_BIN" ]; then
      echo "Error: Apprise binary not found or not executable. Notification could not be sent."
      mklog "WARN: Apprise binary not found or not executable. Notification could not be sent."
    else
      # Convert new line commands "\n" in true new lines
      APPRISE_BODY="${NOTIFY_OUTPUT//\\n/$'\n'}"

      for APPRISE_URL_U in "${APPRISE_URL[@]}"; do
        if [ "$APPRISE_ATTACH" -eq 1 ]; then
          "$APPRISE_BIN" -t "SnapRAID on $(hostname)" -b "$APPRISE_BODY" -a "$TMP_OUTPUT" "$APPRISE_URL_U"
        else
          "$APPRISE_BIN" -t "SnapRAID on $(hostname)" -b "$APPRISE_BODY" "$APPRISE_URL_U"
        fi
      done
    fi
  fi

  if [ "$APPRISE_EMAIL" -eq 1 ]; then
    APPRISE_EMAIL_ATTACH_DO=1
  fi

  if { [ -n "$EMAIL_ADDRESS" ] || [ "$APPRISE_EMAIL" -eq 1 ] || [ -x "$HOOK_NOTIFICATION" ]; } && [ "$MODE" == "fatal" ]; then
    if [ -s "${TMP_OUTPUT:-}" ]; then
      trim_log <"$TMP_OUTPUT" | send_mail
    else
      printf '%s\n' "$NOTIFY_OUTPUT" | send_mail
    fi
  fi

  mklog "WARN: $SUBJECT"
}

show_snapraid_info() {
  local title="$1"
  shift
  local command_output
  command_output=$("$@")
  echo "$title"
  echo "\`\`\`"
  echo "$command_output"
  close_output_and_wait
  output_to_file_screen
  echo "\`\`\`"
  INFO_MESSAGE="$title - \`\`\`$command_output\`\`\`"
  INFO_MESSAGE_DISCORD="$title - $command_output"
}

notify_snapraid_info() {
  if [ "$TELEGRAM" -eq 1 ]; then
    curl -fsS -m 5 --retry 3 -o /dev/null -X POST "https://api.telegram.org/bot$TELEGRAM_TOKEN/sendMessage" \
      -d chat_id="$TELEGRAM_CHAT_ID" \
      --data-urlencode text="$INFO_MESSAGE" \
      -d parse_mode="markdown"
  fi

  if [ "$DISCORD" -eq 1 ]; then
    if [ "${#INFO_MESSAGE_DISCORD}" -gt 1992 ]; then
      curl -fsS -m 5 --retry 3 -o /dev/null -X POST \
        -H 'Content-Type: application/json' \
        -d "{\"content\": \"⚠️ SnapRAID output exceeds Discord's 2000 character limit and was not posted. \"}" \
        "$DISCORD_WEBHOOK_URL"
    else
      local discord_payload
      discord_payload=$(jq -cn --arg content $'```\n'"${INFO_MESSAGE_DISCORD}"$'\n```' '{content: $content}')
      curl -fsS -m 5 --retry 3 -o /dev/null -X POST \
        -H 'Content-Type: application/json' \
        -d "$discord_payload" \
        "$DISCORD_WEBHOOK_URL"
    fi
  fi

  if [ "$APPRISE" -eq 1 ]; then
    if [ -z "${APPRISE_BIN:-}" ] || [ ! -x "$APPRISE_BIN" ]; then
      echo "Error: Apprise binary not found or not executable. Summary notification could not be sent."
      mklog "WARN: Apprise binary not found or not executable. Summary notification could not be sent."
    else
      # Create temp file to attach if needed
      local info_tmp_file=""
      local apprise_attach_args=()
      if [ "${#INFO_MESSAGE}" -gt 2000 ]; then
        info_tmp_file=$(mktemp /tmp/snapraid_info_msg.XXXXXX.txt)
        echo "$INFO_MESSAGE" >"$info_tmp_file"
        apprise_attach_args=(-a "$info_tmp_file")
        APPRISE_BODY="⚠️ SnapRAID output exceeds 2000 characters. The output is attached."
      else
        APPRISE_BODY="$INFO_MESSAGE"
      fi

      for APPRISE_URL_U in "${APPRISE_URL[@]}"; do
        if [[ "$APPRISE_URL_U" == *"discord://"* ]]; then
          # For Discord, use the URL without format (markdown) parameter
          "$APPRISE_BIN" -v -b "$APPRISE_BODY" "${apprise_attach_args[@]}" "$APPRISE_URL_U"
        else
          # For all other services, use markdown formatting
          if [[ "$APPRISE_URL_U" == *"?"* ]]; then
            APPRISE_URL_FORMAT="${APPRISE_URL_U}&format=markdown"
          else
            APPRISE_URL_FORMAT="${APPRISE_URL_U}?format=markdown"
          fi
          "$APPRISE_BIN" -v -b "$APPRISE_BODY" "${apprise_attach_args[@]}" "$APPRISE_URL_FORMAT"
        fi
      done

      # Clean up temp file if it was used
      if [ -n "$info_tmp_file" ]; then
        rm -f "$info_tmp_file"
      fi
    fi
  fi
}

# Trim the log file read from stdin.
trim_log() {
  sed '
    /^Running TOUCH job to timestamp/,/^\TOUCH finished/{
      /^Running TOUCH job to timestamp/!{/^TOUCH finished/!d}
    };
    /^### SnapRAID DIFF/,/^\DIFF finished/{
      /^### SnapRAID DIFF/!{/^DIFF finished/!d}
    };
    /^Unexpected /d;
    /^WARNING! You cannot modify files during a sync\./d;
    /^Rerun the sync command when finished\./d'
}

# Format email body (markdown + SnapRAID smart/status blocks) as responsive HTML.
format_email_html() {
  local py_script
  read -r -d '' py_script <<'PYEOF' || true
import html
import re
import sys

try:
    import markdown
except ImportError:
    markdown = None

FRAME_STYLE = "border:1px solid #d1d5db; border-radius:6px; padding:10px 12px; margin:8px 0;"
PRE_SCROLL_STYLE = "overflow-x:auto; -webkit-overflow-scrolling:touch;"
PRE_STYLE = (
    "white-space:pre; font-family:monospace; font-size:12px; "
    "line-height:1.4; margin:0;"
)


def wrap_pre(raw_text, framed):
    escaped = html.escape(raw_text.strip("\n"))
    style = f"{PRE_SCROLL_STYLE} {FRAME_STYLE}" if framed else f"{PRE_SCROLL_STYLE} margin:6px 0;"
    return f'<div style="{style}"><pre style="{PRE_STYLE}">{escaped}</pre></div>'


def render_bar_list(buckets, caption, framed):
    bar_rows = []
    for label, pct in buckets:
        bar_rows.append(
            "<tr>"
            f'<td style="width:92px; white-space:nowrap; padding:4px 8px 4px 0; font-family:monospace; font-size:12px;">{html.escape(label)}</td>'
            '<td style="padding:4px 0;">'
            '<div style="width:100%; background:rgba(128,128,128,0.18); border-radius:4px; height:10px; overflow:hidden;">'
            f'<div style="width:{pct}%; background:#4b5563; height:10px; border-radius:4px;"></div>'
            "</div>"
            "</td>"
            f'<td style="width:42px; text-align:right; white-space:nowrap; padding:4px 0 4px 8px; font-family:monospace; font-size:12px;">{pct}%</td>'
            "</tr>"
        )

    caption_html = ""
    if caption:
        caption_html = f'<div style="font-size:11px; opacity:0.75; margin-top:6px;">{html.escape(caption)}</div>'

    outer_style = FRAME_STYLE if framed else "margin:8px 0;"
    return (
        f'<div style="{outer_style}">'
        '<table style="width:100%; border-collapse:collapse;">'
        + "".join(bar_rows)
        + "</table>"
        + caption_html
        + "</div>"
    )


def render_code_block(inner_html):
    raw_text = html.unescape(inner_html)
    lines = raw_text.splitlines()

    caption_idx = None
    for idx, line in enumerate(lines):
        if re.match(r"^\s*wait time \(total, less is better\)\s*$", line):
            caption_idx = idx
            break

    if caption_idx is None or caption_idx < 2 or not re.match(r"^\s*\|[_-]+\s*$", lines[caption_idx - 1]):
        return wrap_pre(raw_text, True)

    row_pattern = re.compile(r"^\s*([A-Za-z0-9_.-]+)\s+(\d+)%\s*\|")
    start_idx = caption_idx - 1
    wait_rows = []
    while start_idx > 0:
        m = row_pattern.match(lines[start_idx - 1])
        if not m:
            break
        wait_rows.append((m.group(1), int(m.group(2))))
        start_idx -= 1

    if not wait_rows:
        return wrap_pre(raw_text, True)

    wait_rows.reverse()
    parts = []
    pre_lines = [l for l in lines[:start_idx] if l.strip()]
    if pre_lines:
        parts.append(wrap_pre("\n".join(pre_lines), False))
    parts.append(render_bar_list(wait_rows, lines[caption_idx].strip(), False))
    post_lines = [l for l in lines[caption_idx + 1 :] if l.strip()]
    if post_lines:
        parts.append(wrap_pre("\n".join(post_lines), False))
    return f'<div style="{FRAME_STYLE}">' + "\n".join(parts) + "</div>"


def render_smart_block(raw_text):
    lines = raw_text.splitlines()
    header_idx = None
    for i in range(len(lines) - 1):
        if (
            "Temp" in lines[i]
            and "Power" in lines[i]
            and "Error" in lines[i]
            and "FP" in lines[i]
            and "Size" in lines[i]
            and "Serial" in lines[i + 1]
            and "Device" in lines[i + 1]
            and "Disk" in lines[i + 1]
        ):
            header_idx = i + 2
            break

    if header_idx is None:
        return wrap_pre(raw_text, True)

    rows = []
    footer_start = None
    for idx in range(header_idx, len(lines)):
        line = lines[idx].strip()
        if not line or re.match(r"^-+$", line):
            continue
        parts = line.split()
        if len(parts) == 8 and (parts[0].isdigit() or parts[0] == "-"):
            rows.append((parts, False))
        elif len(parts) == 6 and parts[5].lower() in ("average", "total"):
            rows.append(([parts[0], parts[1], parts[2], parts[3], parts[4], "", "", parts[5]], True))
        else:
            footer_start = idx
            break

    if not rows:
        return wrap_pre(raw_text, True)

    headers = ["Temp (C)", "Power (days)", "Error", "FP", "Size (TB)", "Serial", "Device", "Disk"]
    th_style = (
        "padding:7px 10px; text-align:left; font-weight:600; white-space:nowrap; "
        "border-bottom:1px solid #d1d5db; background:rgba(128,128,128,0.08);"
    )
    td_style = (
        "padding:7px 10px; font-family:monospace; white-space:nowrap; "
        "border-bottom:1px solid #e5e7eb;"
    )

    out = [
        '<div style="overflow-x:auto; -webkit-overflow-scrolling:touch; margin:8px 0; '
        'border:1px solid #d1d5db; border-radius:6px;">',
        '<table style="width:100%; border-collapse:collapse; font-size:12px; text-align:left;">',
        "<thead><tr>" + "".join(f'<th style="{th_style}">{h}</th>' for h in headers) + "</tr></thead>",
        "<tbody>",
    ]
    for cols, is_summary in rows:
        row_style = "font-weight:600; background:rgba(128,128,128,0.06);" if is_summary else ""
        cells = "".join(f'<td style="{td_style}">{html.escape(c)}</td>' for c in cols)
        out.append(f'<tr style="{row_style}">{cells}</tr>')
    out.append("</tbody></table></div>")

    if footer_start is not None:
        footer_lines = [l.strip() for l in lines[footer_start:] if l.strip()]
        if footer_lines:
            footer_html = "<br />".join(html.escape(l) for l in footer_lines)
            out.append(f'<p style="font-size:12px; margin:6px 0 0 0; opacity:0.85;">{footer_html}</p>')

    return "\n".join(out)


def render_status_block(raw_text):
    lines = raw_text.splitlines()

    # Locate the ASCII histogram (lines with '|' followed by a 'days ago' axis)
    axis_idx = None
    zero_idx = None
    top_idx = None
    for idx, line in enumerate(lines):
        if "days ago" in line and idx > 0 and "|" in lines[idx - 1]:
            axis_idx = idx
            zero_idx = idx - 1
            break

    if axis_idx is None:
        return wrap_pre(raw_text, True)

    top_idx = zero_idx
    while top_idx > 0 and "|" in lines[top_idx - 1]:
        top_idx -= 1

    graph_lines = lines[top_idx : zero_idx + 1]
    axis_line = lines[axis_idx]
    pre_graph = [l for l in lines[:top_idx] if l.strip()]
    post_graph = [l for l in lines[axis_idx + 1 :] if l.strip()]

    # Parse day buckets from the x-axis
    bucket_matches = list(re.finditer(r"\d+", axis_line))
    if not bucket_matches or not graph_lines:
        return wrap_pre(raw_text, True)

    bar_start = graph_lines[0].find("|") + 1
    total_rows = len(graph_lines)
    buckets = []
    # Reverse so newest (0 days ago) appears first, matching Option 3 preview
    for m in reversed(bucket_matches):
        day_val = m.group(0)
        col_lo = max(bar_start, m.start() - 1)
        col_hi = m.end() + 2
        height_rows = 0
        # Walk from bottom (0%|) up to top (100%|)
        for r_idx, g_line in enumerate(reversed(graph_lines), start=1):
            segment = g_line[col_lo:col_hi] if len(g_line) > col_lo else ""
            if "*" in segment or "o" in segment:
                height_rows = r_idx
        pct = round((height_rows * 100) / total_rows)
        buckets.append((f"{day_val} days ago", pct))

    parts = []
    if pre_graph:
        parts.append(wrap_pre("\n".join(pre_graph), False))

    if post_graph:
        summary_html = "<br />".join(html.escape(l.strip()) for l in post_graph)
        parts.append(
            f'<div style="font-size:12px; line-height:1.5; margin:6px 0;">{summary_html}</div>'
        )

    parts.append(render_bar_list(buckets, None, False))
    return f'<div style="{FRAME_STYLE}">' + "\n".join(parts) + "</div>"


def main():
    raw_input = sys.stdin.read()
    if markdown is None:
        sys.stderr.write(
            "WARNING: python3-markdown is not installed. Falling back to plain preformatted HTML email.\n"
        )
        document = (
            '<!DOCTYPE html><html><head><meta charset="UTF-8">'
            '<meta name="viewport" content="width=device-width, initial-scale=1.0"></head>'
            '<body style="font-family:-apple-system,BlinkMacSystemFont,\'Segoe UI\',Roboto,sans-serif;'
            'font-size:13px;line-height:1.5;margin:0;padding:12px;">'
            f"{wrap_pre(raw_input, True)}</body></html>"
        )
        sys.stdout.write(document)
        return

    placeholders = {}

    def extract_fenced(pattern, renderer, text):
        def _repl(match):
            heading = match.group(1)
            block_body = match.group(2)
            token = f"@@SNAPRAID_BLOCK_{len(placeholders)}@@"
            placeholders[token] = renderer(block_body)
            return f"{heading}\n\n{token}\n\n"

        return re.sub(pattern, _repl, text, flags=re.MULTILINE | re.DOTALL)

    text = extract_fenced(r"^(### SnapRAID Smart)\s*\n```\s*\n(.*?)```", render_smart_block, raw_input)
    text = extract_fenced(r"^(### SnapRAID Status)\s*\n```\s*\n(.*?)```", render_status_block, text)

    normalized_lines = []
    in_fence = False
    for line in text.splitlines():
        if re.match(r"^```\s*$", line):
            if not in_fence:
                normalized_lines.append("")
                normalized_lines.append("```")
                in_fence = True
            else:
                normalized_lines.append("```")
                normalized_lines.append("")
                in_fence = False
        elif in_fence:
            normalized_lines.append(line)
        elif line.strip() in placeholders:
            normalized_lines.append("")
            normalized_lines.append(line.strip())
            normalized_lines.append("")
        elif not line.strip() or re.match(r"^ -*$", line):
            continue
        else:
            normalized_lines.append(line + "  ")

    html_body = markdown.markdown("\n".join(normalized_lines), extensions=["fenced_code"])

    # Ensure fenced code blocks render wait-time charts as bars or scrollable <pre>,
    # while leaving inline <code> spans untouched.
    html_body = re.sub(
        r"<pre><code[^>]*>(.*?)</code></pre>",
        lambda m: render_code_block(m.group(1)),
        html_body,
        flags=re.DOTALL,
    )

    for token, rendered in placeholders.items():
        html_body = html_body.replace(f"<p>{token}</p>", rendered)
        html_body = html_body.replace(token, rendered)

    document = (
        '<!DOCTYPE html><html><head><meta charset="UTF-8">'
        '<meta name="viewport" content="width=device-width, initial-scale=1.0"></head>'
        '<body style="font-family:-apple-system,BlinkMacSystemFont,\'Segoe UI\',Roboto,sans-serif;'
        'font-size:13px;line-height:1.5;margin:0;padding:12px;">'
        f"{html_body}</body></html>"
    )
    sys.stdout.write(document)


if __name__ == "__main__":
    main()
PYEOF
  python3 -c "$py_script"
}

# Process and mail the email body read from stdin.
send_mail() {
  local raw_body body
  raw_body=$(cat)
  if ! body=$(printf '%s\n' "$raw_body" | format_email_html) || [ -z "$body" ]; then
    echo "WARNING: Failed to format email as HTML (is python3/python3-markdown installed?). Sending plain text fallback."
    mklog "WARN: Failed to format email as HTML. Sending plain text fallback."
    body="$raw_body"
  fi

  if [ -x "$HOOK_NOTIFICATION" ]; then
    echo -e "Notification user script is set. Calling it as user ${AIO_CALLER_USER:-nobody} [$(date)]"
    if command_exists runuser; then
      runuser -u "${AIO_CALLER_USER:-nobody}" -- "$HOOK_NOTIFICATION" "$SUBJECT" "$body"
    else
      sudo -u "${AIO_CALLER_USER:-nobody}" "$HOOK_NOTIFICATION" "$SUBJECT" "$body"
    fi
  elif [ "$APPRISE_EMAIL" -eq 1 ]; then
    echo "Sending email report using Apprise service."
    if [ -z "${APPRISE_BIN:-}" ] || [ ! -x "$APPRISE_BIN" ]; then
      echo "Error: Apprise binary not found or not executable. Email report could not be sent."
      mklog "ERROR: Apprise binary not found or not executable. Email report could not be sent."
    elif [ "$APPRISE_EMAIL_ATTACH" -eq 1 ] && [ "$APPRISE_EMAIL_ATTACH_DO" -eq 1 ]; then
      "$APPRISE_BIN" -vv -i "html" -t "$SUBJECT" -b "$body" -a "$TMP_OUTPUT" "$APPRISE_EMAIL_URL"
    else
      "$APPRISE_BIN" -vv -i "html" -t "$SUBJECT" -b "$body" "$APPRISE_EMAIL_URL"
    fi
  elif [ "$EMAIL_ADDRESS" ]; then
    echo -e "Email address is set. Sending email report to **$EMAIL_ADDRESS** [$(date)]"
    if [ -z "$MAIL_BIN" ]; then
      echo -e "No mail program set in MAIL_BIN, you must set it to send email."
    else
      # Check if mailx is executable
      if ! command -v "$MAIL_BIN" &>/dev/null; then
        echo -e "$MAIL_BIN not found, you must install it to send email."
      else
        # Try to determine if the mailx version is the incompatible one
        MAILX_VERSION=$($MAIL_BIN -V 2>/dev/null || echo "unknown")
        if [[ "$MAILX_VERSION" == *"12.5 7/5/10"* ]]; then
          echo "Incompatible version of mailx found, using sendmail instead."
          (
            echo To: "$EMAIL_ADDRESS"
            echo From: "$FROM_EMAIL_ADDRESS"
            echo "Content-Type: text/html;"
            echo Subject: "$SUBJECT"
            echo
            echo "$body"
          ) | sendmail -t
        else
          $MAIL_BIN -a 'Content-Type: text/html; charset=UTF-8' -s "$SUBJECT" -r "$FROM_EMAIL_ADDRESS" "$EMAIL_ADDRESS" \
            < <(echo "$body")
        fi
      fi
    fi
  fi

}

# Due to how process substitution and newer bash versions work, this function
# stops the output stream which allows wait stops wait from hanging on the tee
# process. If we do not do this and use normal 'wait' the processes will wait
# forever as newer bash version will wait for the process substitution to
# finish. Probably not the best way of 'fixing' this issue. Someone with more
# knowledge can provide better insight.
close_output_and_wait() {
  # shellcheck disable=SC2261
  exec >&"$OUT" 2>&"$ERROR"
  if [ "${OUT:-0}" -gt 2 ]; then
    exec {OUT}>&-
    OUT=1
  fi
  if [ "${ERROR:-0}" -gt 2 ]; then
    exec {ERROR}>&-
    ERROR=2
  fi
  if [ -n "${TEE_PID:-}" ]; then
    wait "$TEE_PID" 2>/dev/null || true
    TEE_PID=""
  else
    CHILD_PID=$(pgrep -P $$)
    if [ -n "$CHILD_PID" ]; then
      # shellcheck disable=SC2086
      wait $CHILD_PID 2>/dev/null || true
    fi
  fi
}

# Redirects output to file and screen. Open a new tee process.
output_to_file_screen() {
  # redirect all output to screen and file
  exec {OUT}>&1 {ERROR}>&2
  # NOTE: Not preferred format but valid: exec &> >(tee -ia "${TMP_OUTPUT}" )
  exec > >(tee -a "${TMP_OUTPUT}") 2>&1
  TEE_PID=$!
}

# Sends important messages to syslog
mklog() {
  [[ "$*" =~ ^([A-Za-z]*):\ (.*) ]] \
    && {
      PRIORITY=${BASH_REMATCH[1]}   # INFO, DEBUG, WARN
      LOGMESSAGE=${BASH_REMATCH[2]} # the Log-Message
    }
  echo "$(date '+[%Y-%m-%d %H:%M:%S]') $(basename "$0"): $PRIORITY: '$LOGMESSAGE'" >>"$SNAPRAID_LOG"
}

# Emergency syslog function when no config is found, using default log location
mklog_noconfig() {
  [[ "$*" =~ ^([A-Za-z]*):\ (.*) ]] \
    && {
      PRIORITY=${BASH_REMATCH[1]}   # INFO, DEBUG, WARN
      LOGMESSAGE=${BASH_REMATCH[2]} # the Log-Message
    }
  echo "$(date '+[%Y-%m-%d %H:%M:%S]') $(basename "$0"): $PRIORITY: '$LOGMESSAGE'" >>"/var/log/snapraid.log"
}

# Function to check and install packages if not found
check_and_install() {
  PACKAGE_NAME="$1"

  # If dpkg is missing, skip the check but warn the user
  if ! command_exists dpkg; then
    echo "WARNING: dpkg not found. Cannot check or install $PACKAGE_NAME. Please ensure it's installed manually."
    mklog "WARN: dpkg not found. Skipping check/install for $PACKAGE_NAME."
    return
  fi

  # Check if package is already installed
  if ! dpkg-query -W -f='${Status}' "$PACKAGE_NAME" 2>/dev/null | grep -q "ok installed"; then
    echo "$PACKAGE_NAME not found. Attempting to install..."
    mklog "INFO: Attempting to install missing package: $PACKAGE_NAME"

    if ! apt-get -qq install -y "$PACKAGE_NAME" >/dev/null 2>&1; then
      echo "ERROR: Failed to install $PACKAGE_NAME"
      mklog "ERROR: apt-get failed to install $PACKAGE_NAME"
      return 1
    fi

    # Verify again after install
    if ! dpkg-query -W -f='${Status}' "$PACKAGE_NAME" 2>/dev/null | grep -q "ok installed"; then
      echo "ERROR: $PACKAGE_NAME still not installed after attempting installation."
      mklog "ERROR: $PACKAGE_NAME still missing after install attempt."
      return 1
    fi

    echo "$PACKAGE_NAME installed successfully."
    mklog "INFO: $PACKAGE_NAME installed successfully."
  fi
}

# Get a user's HOME via passwd DB (no eval/tilde)
user_home() { getent passwd "$1" | awk -F: '{print $6}'; }

# Run a one-liner as a login shell for user (prefer runuser, fallback to su)
as_user_login() {
  local u="$1"
  shift
  if command_exists runuser; then
    runuser -l "$u" -c "$*" 2>/dev/null
  else
    su - "$u" -c "$*" 2>/dev/null
  fi
}

check_and_install_apprise() {
  # Fast path: check if apprise is already available in PATH or standard system locations
  if command_exists apprise; then
    APPRISE_BIN="$(command -v apprise)"
    export APPRISE_BIN
    return 0
  elif [ -x "/usr/local/bin/apprise" ]; then
    APPRISE_BIN="/usr/local/bin/apprise"
    export APPRISE_BIN
    return 0
  elif [ -x "/usr/bin/apprise" ]; then
    APPRISE_BIN="/usr/bin/apprise"
    export APPRISE_BIN
    return 0
  fi

  # Decide owner: original caller if available, else root
  local USER_TO_RUN="${AIO_CALLER_USER:-root}"
  local HOME_TO_RUN
  HOME_TO_RUN="$(user_home "$USER_TO_RUN")"
  [ -z "$HOME_TO_RUN" ] && HOME_TO_RUN="/root"

  # Ensure pipx exists (system-wide)
  if ! command_exists pipx; then
    if ! command_exists apt-get; then
      echo "Error: apt-get not found and /usr/bin/apprise missing."
      return 1
    fi
    echo "Installing pipx..."
    apt-get -qq update && DEBIAN_FRONTEND=noninteractive apt-get -qq install -y pipx \
      || {
        echo "Error: pipx installation failed."
        return 1
      }
  fi

  # Resolve user's current pipx bin dir and look for apprise there
  #    (fast path if user already has it)
  local PIPX_BIN_DIR_USER
  PIPX_BIN_DIR_USER="$(as_user_login "$USER_TO_RUN" 'pipx environment 2>/dev/null | sed -n "s/^PIPX_BIN_DIR=//p"')"
  if [ -n "$PIPX_BIN_DIR_USER" ] && [ -x "$PIPX_BIN_DIR_USER/apprise" ]; then
    APPRISE_BIN="$PIPX_BIN_DIR_USER/apprise"
    export APPRISE_BIN
    return 0
  fi

  # Also check common default shim path
  if [ -x "$HOME_TO_RUN/.local/bin/apprise" ]; then
    APPRISE_BIN="$HOME_TO_RUN/.local/bin/apprise"
    export APPRISE_BIN
    return 0
  fi

  # Install Apprise with pipx (for the owner), then resolve again
  echo "Apprise not found; installing with pipx for '$USER_TO_RUN'..."
  if [ "$USER_TO_RUN" != "root" ]; then
    as_user_login "$USER_TO_RUN" 'pipx install apprise' \
      || { echo "WARN: pipx install for $USER_TO_RUN failed."; }
  else
    pipx install apprise || { echo "WARN: pipx install for root failed."; }
  fi
  # Recompute user’s pipx bin dir and shim
  PIPX_BIN_DIR_USER="$(as_user_login "$USER_TO_RUN" 'pipx environment 2>/dev/null | sed -n "s/^PIPX_BIN_DIR=//p"')"
  if [ -n "$PIPX_BIN_DIR_USER" ] && [ -x "$PIPX_BIN_DIR_USER/apprise" ]; then
    APPRISE_BIN="$PIPX_BIN_DIR_USER/apprise"
  elif [ -x "$HOME_TO_RUN/.local/bin/apprise" ]; then
    APPRISE_BIN="$HOME_TO_RUN/.local/bin/apprise"
  elif command_exists apprise; then
    APPRISE_BIN="$(command -v apprise)"
  elif [ -x "/usr/local/bin/apprise" ]; then
    APPRISE_BIN="/usr/local/bin/apprise"
  elif [ -x "/usr/bin/apprise" ]; then
    APPRISE_BIN="/usr/bin/apprise"
  fi

  # Final check & export
  if [ -z "${APPRISE_BIN:-}" ] || [ ! -x "$APPRISE_BIN" ]; then
    echo "Error: could not resolve apprise binary."
    echo "Debug:"
    echo "  USER_TO_RUN=$USER_TO_RUN"
    echo "  HOME_TO_RUN=$HOME_TO_RUN"
    echo "  PIPX_BIN_DIR_USER=$PIPX_BIN_DIR_USER"
    return 1
  fi

  export APPRISE_BIN
  return 0
}

# Check OMV Version
check_omv_version() {
  OMV_VERSION=0
  if command_exists dpkg-query; then
    if dpkg-query -W -f='${Status}' openmediavault 2>/dev/null | grep -q "install ok installed"; then
      version=$(dpkg-query -W -f='${Version}' openmediavault)
      if [[ -n "$version" ]]; then
        major_version=$(echo "$version" | cut -d. -f1)
        if [[ "$major_version" -ge 7 ]]; then
          OMV_VERSION=7
        else
          OMV_VERSION=6
        fi
      fi
    fi
  fi
}

# Pick Snapraid config file for OMV7
pick_snapraid_conf_file() {
  search_conf_files "/etc/snapraid"
  result=$?
  if [ $result -eq 0 ]; then
    # Only one SnapRAID config file found, proceeding
    echo "Proceeding with the omv-snapraid .conf file: $SNAPRAID_CONF"
  elif [ $result -eq 2 ]; then
    # Multiple SnapRAID config files found, stopping the script
    local ERROR_MSG="Stopping the script due to multiple SnapRAID configuration files. Please choose one config file and update your settings in the script-config file at $CONFIG_FILE. Available SnapRAID config files:"
    echo "$ERROR_MSG"

    local FILE_LIST=""
    for file in "${conf_files[@]}"; do
      echo "$file"
      FILE_LIST="$FILE_LIST\n- $file"
    done

    mklog "WARN: Stopping the script due to multiple SnapRAID configuration files. Please choose one config file and update your settings."
    SUBJECT="[WARNING] - Multiple SnapRAID configuration files!"
    NOTIFY_OUTPUT="$SUBJECT\n\n$ERROR_MSG$FILE_LIST"
    notify_warning "fatal"
    exit 1

  else
    # No SnapRAID conf file found, stopping the script
    echo "SnapRAID configuration file not found. The script cannot be run! Please check your settings, because the specified file ""$SNAPRAID_CONF"" does not exist."
    mklog "WARN: SnapRAID configuration file not found. The script cannot be run! Please check your settings, because the specified file ""$SNAPRAID_CONF"" does not exist."
    SUBJECT="[WARNING] - SnapRAID configuration file not found!"
    FORMATTED_CONF="\`$SNAPRAID_CONF\`"
    NOTIFY_OUTPUT="$SUBJECT The script cannot be run! Please check your settings, because the specified file $FORMATTED_CONF does not exist."
    notify_warning "fatal"
    exit 1
  fi
}
# Search SnapRAID config file for OMV7
search_conf_files() {
  folder="$1"

  # Check if the directory exists
  if [ ! -d "$folder" ]; then
    echo "Directory $folder does not exist."
    return 1
  fi

  shopt -s nullglob
  conf_files=("$folder"/omv-snapraid-*.conf)
  shopt -u nullglob

  #echo "Searching in folder: $folder"
  #echo "Found files matching pattern: ${conf_files[@]}"

  # if no files are found
  if [ ${#conf_files[@]} -eq 0 ]; then
    return 1
    # if one file is found
  elif [ ${#conf_files[@]} -eq 1 ]; then
    SNAPRAID_CONF="${conf_files[0]}"
    return 0
    # if multiple files are found
  else
    return 2
  fi
}

# Extract SnapRAID info (content and parity files) from the config file
extract_snapraid_info() {
  # Extract info from SnapRAID config (ignore comments and empty lines)
  SNAPRAID_CONF_LINES=$(grep -v -E '^[[:space:]]*([#;]|$)' "$SNAPRAID_CONF")

  IFS=$'\n'
  # Build an array of content files
  mapfile -t CONTENT_FILES < <(echo "$SNAPRAID_CONF_LINES" \
    | sed -nE 's/^[[:space:]]*content[[:space:]]+//p' \
    | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' \
    | sed '/^[[:space:]]*$/d')

  # Build an array of parity files
  mapfile -t PARITY_FILES < <(echo "$SNAPRAID_CONF_LINES" \
    | sed -nE 's/^[[:space:]]*([1-6z]-)?parity[[:space:]]+//p' \
    | tr ',' '\n' \
    | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' \
    | sed '/^[[:space:]]*$/d')

  unset IFS
}

# Run SnapRAID status to check for the previous sync
check_snapraid_status() {
  # Run snapraid status command and capture the output
  local snapraid_status_output
  snapraid_status_output=$("$SNAPRAID_BIN" status -c "$SNAPRAID_CONF")

  # Check for the "No sync is in progress" message
  if echo "$snapraid_status_output" | grep -q "No sync is in progress"; then
    echo "Previous sync completed successfully, proceeding."
    mklog "INFO: Previous sync completed successfully, proceeding."
    SNAPRAID_STATUS=0

    # Check for the "NOT fully synced" warning message
  elif echo "$snapraid_status_output" | grep -q "WARNING! The array is NOT fully synced."; then
    if [ "$BYPASS_SYNC_ERROR" = true ]; then
      echo "Previous sync did not complete successfully, proceeding anyway (bypass enabled)."
      mklog "WARN: Previous sync did not complete successfully, proceeding anyway (bypass enabled)."
      SNAPRAID_STATUS=0
    else
      mklog "WARN: The array is NOT fully synced. Stopping the script."
      SNAPRAID_STATUS=1
    fi
  else
    # If neither message is found, handle the unknown state
    mklog "WARN: The array status is unknown. If this is a new array that has never been synced, run 'snapraid sync' manually first to initialize it. Stopping the script."
    SNAPRAID_STATUS=2
  fi
}

# Function to check if the script is running as root
check_root() {
  if [ "$(id -u)" -ne 0 ]; then
    echo "This script must be run as root. Exiting."
    mklog "ERROR: Script not run as root. Exiting."
    SUBJECT="[WARNING] - Script not run as root. Exiting. $EMAIL_SUBJECT_PREFIX"
    NOTIFY_OUTPUT="$SUBJECT"
    notify_warning "fatal"
    exit 1
  fi
}

# Function to parse command arguments
parse_cmd_arguments() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --config)
        if [[ -n "$2" && "$2" != --* ]]; then
          CONFIG_FILE="$2"
          shift 2
        else
          echo "Error: --config requires a path argument."
          exit 1
        fi
        ;;
      --force-sync)
        FORCE_SYNC=true
        SYNC_WARN_THRESHOLD=0
        shift
        ;;
      --force-zero)
        FORCE_ZERO_CLI=true
        FORCE_ZERO=1
        shift
        ;;
      --bypass-sync-error)
        BYPASS_SYNC_ERROR=true
        shift
        ;;
      --dry-run)
        DRY_RUN=true
        shift
        ;;
      --help)
        echo "Usage: $0 [--config <path>] [--force-sync] [--force-zero] [--bypass-sync-error] [--dry-run]"
        exit 0
        ;;
      *)
        echo "Unknown option: $1"
        echo "Use --help to see usage."
        exit 1
        ;;
    esac
  done
}

is_dry_run() { [ "$DRY_RUN" = true ]; }

# Basic email sanity check
is_valid_email() {
  local email="$1"
  [[ -n "$email" ]] || return 1
  [[ "$email" =~ [[:space:]] ]] && return 1
  [[ "$email" =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]]
}

# Set TRAP
trap final_cleanup INT EXIT

main "$@"
