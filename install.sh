#!/usr/bin/env bash
########################################################################
#                                                                      #
#   Installer & Upgrader for snapraid-aio-script                       #
#   https://github.com/auanasgheps/snapraid-aio-script                 #
#                                                                      #
########################################################################

set -euo pipefail

REPO_OWNER="auanasgheps"
REPO_NAME="snapraid-aio-script"
DEFAULT_INSTALL_DIR="/usr/sbin/snapraid-aio"
GITHUB_API_BASE="https://api.github.com/repos/${REPO_OWNER}/${REPO_NAME}"

# Explicit allowlist of system-section keys that users are documented to override.
OVERRIDABLE_SYSTEM_KEYS=("SNAPRAID_BIN" "MAIL_BIN" "EMAIL_SUBJECT_PREFIX" "TMP_OUTPUT" "SNAPRAID_LOG")

# CLI option defaults
TARGET_DIR=""
TARGET_DIR_EXPLICIT=false
REQUESTED_VERSION=""
SOURCE_DIR=""
CONFIG_ONLY=false
DRY_RUN=false
FORCE=false

# Temp directory cleaned up on exit
TMP_DIR=""

cleanup() {
  if [ -n "$TMP_DIR" ] && [ -d "$TMP_DIR" ]; then
    rm -rf "$TMP_DIR"
  fi
}
trap cleanup INT EXIT

command_exists() { command -v "$1" >/dev/null 2>&1; }

log_info() { printf '%s\n' "$*"; }
log_warn() { printf 'WARNING: %s\n' "$*" >&2; }
log_error() { printf 'ERROR: %s\n' "$*" >&2; }

print_help() {
  cat <<EOF
Usage: $0 [OPTIONS]

Install or upgrade snapraid-aio-script and safely migrate script-config.conf.

Options:
  --dir <path>         Target directory (default: auto-detected existing install,
                       else ${DEFAULT_INSTALL_DIR})
  --version <tag>      Install a specific release tag (e.g. v3.5); defaults to latest
  --source-dir <path>  Install/upgrade from a local directory (offline or testing)
  --config-only        Only migrate existing script-config.conf against the new template
  --dry-run            Preview actions and config migration without modifying files
  --force              Proceed even if installed version matches target version
  --help               Show this help message and exit 0
EOF
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --dir)
        if [[ -z "${2:-}" || "$2" == --* ]]; then
          log_error "--dir requires a path argument."
          exit 1
        fi
        TARGET_DIR="$2"
        TARGET_DIR_EXPLICIT=true
        shift 2
        ;;
      --version)
        if [[ -z "${2:-}" || "$2" == --* ]]; then
          log_error "--version requires a release tag argument."
          exit 1
        fi
        REQUESTED_VERSION="$2"
        shift 2
        ;;
      --source-dir)
        if [[ -z "${2:-}" || "$2" == --* ]]; then
          log_error "--source-dir requires a path argument."
          exit 1
        fi
        SOURCE_DIR="$2"
        shift 2
        ;;
      --config-only)
        CONFIG_ONLY=true
        shift
        ;;
      --dry-run)
        DRY_RUN=true
        shift
        ;;
      --force)
        FORCE=true
        shift
        ;;
      --help)
        print_help
        exit 0
        ;;
      *)
        log_error "Unknown option: $1"
        log_error "Use --help to see usage."
        exit 1
        ;;
    esac
  done
}

detect_target_dir() {
  local candidates=(
    "/usr/sbin/snapraid-aio"
    "/opt/snapraid-aio-script"
    "/usr/sbin/snapraid"
    "/usr/sbin"
    "/usr/local/sbin"
    "/usr/local/bin"
  )
  local candidate
  for candidate in "${candidates[@]}"; do
    if [ -f "${candidate}/snapraid-aio-script.sh" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  printf '%s\n' "$DEFAULT_INSTALL_DIR"
}

check_target_writable() {
  local dir="$1"
  local probe="$dir"
  while [ ! -e "$probe" ]; do
    local parent
    parent="$(dirname "$probe")"
    if [ "$parent" = "$probe" ]; then
      break
    fi
    probe="$parent"
  done
  if [ ! -w "$probe" ]; then
    log_error "Cannot write to '${dir}' (permission denied at '${probe}'). Please re-run as root (e.g. with sudo)."
    exit 1
  fi
}

check_not_package_managed() {
  local target_script="$1"
  if command_exists dpkg && [ -e "$target_script" ]; then
    local pkg_info=""
    if pkg_info="$(dpkg -S "$target_script" 2>/dev/null)"; then
      local pkg_name="${pkg_info%%:*}"
      log_error "'${target_script}' is managed by package '${pkg_name}'."
      log_error "Upgrade it via apt / OpenMediaVault WebGUI instead of running install.sh."
      exit 1
    fi
  fi
}

strip_cr() {
  printf '%s' "${1%$'\r'}"
}

read_assigned_version() {
  local file="$1"
  local var_name="$2"
  if [ ! -f "$file" ]; then
    printf 'unknown\n'
    return 0
  fi
  local line=""
  line="$(grep -E "^[[:space:]]*${var_name}=" "$file" 2>/dev/null | tail -n 1 || true)"
  if [ -z "$line" ]; then
    printf 'unknown\n'
    return 0
  fi
  line="$(strip_cr "$line")"
  local rhs="${line#*=}"
  # Remove trailing inline comment outside quotes when value is quoted
  if [[ "$rhs" =~ ^\"([^\"]*)\" ]]; then
    printf '%s\n' "${BASH_REMATCH[1]}"
  elif [[ "$rhs" =~ ^\'([^\']*)\' ]]; then
    printf '%s\n' "${BASH_REMATCH[1]}"
  else
    rhs="${rhs%%#*}"
    rhs="${rhs#"${rhs%%[![:space:]]*}"}"
    rhs="${rhs%"${rhs##*[![:space:]]}"}"
    printf '%s\n' "${rhs:-unknown}"
  fi
}

is_overridable_system_key() {
  local key="$1"
  local allowed
  for allowed in "${OVERRIDABLE_SYSTEM_KEYS[@]}"; do
    if [ "$key" = "$allowed" ]; then
      return 0
    fi
  done
  return 1
}

# Returns 0 when an array assignment's parentheses are balanced outside quotes/escapes.
is_array_balanced() {
  local text="$1"
  local len="${#text}"
  local i=0
  local ch=""
  local in_single=false
  local in_double=false
  local escaped=false
  local depth=0
  local seen_open=false

  while [ "$i" -lt "$len" ]; do
    ch="${text:$i:1}"
    if $escaped; then
      escaped=false
    elif $in_single; then
      if [ "$ch" = "'" ]; then
        in_single=false
      fi
    elif $in_double; then
      if [ "$ch" = '\' ]; then
        escaped=true
      elif [ "$ch" = '"' ]; then
        in_double=false
      fi
    else
      case "$ch" in
        '\') escaped=true ;;
        "'") in_single=true ;;
        '"') in_double=true ;;
        '#')
          # Skip rest of current line as a comment
          while [ "$i" -lt "$len" ] && [ "${text:$i:1}" != $'\n' ]; do
            i=$((i + 1))
          done
          ;;
        '(')
          depth=$((depth + 1))
          seen_open=true
          ;;
        ')')
          depth=$((depth - 1))
          ;;
      esac
    fi
    i=$((i + 1))
  done

  if $seen_open && [ "$depth" -le 0 ] && ! $in_single && ! $in_double; then
    return 0
  fi
  return 1
}

file_has_user_markers() {
  local file="$1"
  grep -q 'USER CONFIGURATION START' "$file" && grep -q 'USER CONFIGURATION END' "$file"
}

# Parse raw Bash assignments from <file> into associative array <out_map>
# and indexed array <out_order> (preserving unique keys in order of first appearance).
# Never sources or executes <file>.
# mode: "all" | "user_only" | "system_overridable"
parse_config_file() {
  local file="$1"
  local mode="$2"
  local -n out_map="$3"
  local -n out_order="$4"

  local in_user_section=false
  local past_user_section=false
  local line=""
  local raw_line=""
  local key=""
  local rhs=""
  local full_assignment=""

  while IFS= read -r raw_line || [ -n "$raw_line" ]; do
    line="$(strip_cr "$raw_line")"

    if [[ "$line" == *"USER CONFIGURATION START"* ]]; then
      in_user_section=true
      continue
    fi
    if [[ "$line" == *"USER CONFIGURATION END"* ]]; then
      in_user_section=false
      past_user_section=true
      continue
    fi

    if [[ "$line" =~ ^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]]; then
      key="${BASH_REMATCH[1]}"
      rhs="${BASH_REMATCH[2]}"
      full_assignment="$line"

      # Handle multiline array assignment: KEY=( ... )
      if [[ "$rhs" == "("* ]] && ! is_array_balanced "$rhs"; then
        local cont_raw=""
        local cont_line=""
        while IFS= read -r cont_raw || [ -n "$cont_raw" ]; do
          cont_line="$(strip_cr "$cont_raw")"
          full_assignment="${full_assignment}"$'\n'"${cont_line}"
          if is_array_balanced "${full_assignment#*=}"; then
            break
          fi
        done
      fi

      local include=false
      case "$mode" in
        all)
          include=true
          ;;
        user_only)
          if $in_user_section; then
            include=true
          fi
          ;;
        system_overridable)
          if $past_user_section && is_overridable_system_key "$key"; then
            include=true
          fi
          ;;
      esac

      if $include; then
        if [ -z "${out_map[$key]+x}" ]; then
          out_order+=("$key")
        fi
        out_map["$key"]="$full_assignment"
      fi
    fi
  done <"$file"
}

# Migrate values from <old_conf> into <new_template>, writing result to <out_conf>.
# Populates global summary arrays: MIGRATED_KEYS, ADDED_KEYS, UNKNOWN_KEYS.
migrate_config() {
  local old_conf="$1"
  local new_template="$2"
  local out_conf="$3"

  MIGRATED_KEYS=()
  ADDED_KEYS=()
  UNKNOWN_KEYS=()

  local -A old_user_map=()
  local old_user_order=()
  local -A old_sys_map=()
  # shellcheck disable=SC2034
  local old_sys_order=()
  local -A seen_in_new=()

  if file_has_user_markers "$old_conf"; then
    parse_config_file "$old_conf" "user_only" old_user_map old_user_order
    parse_config_file "$old_conf" "system_overridable" old_sys_map old_sys_order
  else
    # Fallback for legacy configs without section markers:
    # parse all keys and let the new template's sections decide what migrates.
    parse_config_file "$old_conf" "all" old_user_map old_user_order
  fi

  local in_user_section=false
  local past_user_section=false
  local raw_line=""
  local line=""
  local key=""
  local rhs=""
  local new_assignment=""

  : >"$out_conf"

  while IFS= read -r raw_line || [ -n "$raw_line" ]; do
    line="$(strip_cr "$raw_line")"

    if [[ "$line" == *"USER CONFIGURATION START"* ]]; then
      in_user_section=true
      printf '%s\n' "$line" >>"$out_conf"
      continue
    fi
    if [[ "$line" == *"USER CONFIGURATION END"* ]]; then
      in_user_section=false
      past_user_section=true
      printf '%s\n' "$line" >>"$out_conf"
      continue
    fi

    if [[ "$line" =~ ^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]]; then
      key="${BASH_REMATCH[1]}"
      rhs="${BASH_REMATCH[2]}"
      new_assignment="$line"

      # Consume multiline array assignment in the new template
      if [[ "$rhs" == "("* ]] && ! is_array_balanced "$rhs"; then
        local cont_raw=""
        local cont_line=""
        while IFS= read -r cont_raw || [ -n "$cont_raw" ]; do
          cont_line="$(strip_cr "$cont_raw")"
          new_assignment="${new_assignment}"$'\n'"${cont_line}"
          if is_array_balanced "${new_assignment#*=}"; then
            break
          fi
        done
      fi

      # CONFIG_VERSION always comes from the new template
      if [ "$key" = "CONFIG_VERSION" ]; then
        printf '%s\n' "$new_assignment" >>"$out_conf"
        seen_in_new["$key"]=1
        continue
      fi

      if $in_user_section; then
        seen_in_new["$key"]=1
        if [ -n "${old_user_map[$key]+x}" ]; then
          printf '%s\n' "${old_user_map[$key]}" >>"$out_conf"
          MIGRATED_KEYS+=("$key")
        else
          printf '%s\n' "$new_assignment" >>"$out_conf"
          ADDED_KEYS+=("$key=${rhs}")
        fi
        continue
      fi

      if $past_user_section && is_overridable_system_key "$key"; then
        seen_in_new["$key"]=1
        local old_sys_val=""
        if [ -n "${old_sys_map[$key]+x}" ]; then
          old_sys_val="${old_sys_map[$key]}"
        elif [ -n "${old_user_map[$key]+x}" ]; then
          old_sys_val="${old_user_map[$key]}"
        fi

        # Do not carry over the unmodified legacy v3.3.x default SNAPRAID_BIN
        # so upgrades benefit from dynamic "$(command -v snapraid)" lookup.
        if [ "$key" = "SNAPRAID_BIN" ] && [ "$old_sys_val" = 'SNAPRAID_BIN="/usr/bin/snapraid"' ]; then
          printf '%s\n' "$new_assignment" >>"$out_conf"
        elif [ -n "$old_sys_val" ] && [ "$old_sys_val" != "$new_assignment" ]; then
          printf '%s\n' "$old_sys_val" >>"$out_conf"
          MIGRATED_KEYS+=("$key")
        else
          printf '%s\n' "$new_assignment" >>"$out_conf"
        fi
        continue
      fi

      # Internal runtime variable: always keep new template value
      seen_in_new["$key"]=1
      printf '%s\n' "$new_assignment" >>"$out_conf"
      continue
    fi

    printf '%s\n' "$line" >>"$out_conf"
  done <"$new_template"

  local old_key
  for old_key in "${old_user_order[@]}"; do
    if [ "$old_key" = "CONFIG_VERSION" ]; then
      continue
    fi
    if [ -z "${seen_in_new[$old_key]+x}" ]; then
      UNKNOWN_KEYS+=("$old_key")
    fi
  done
}

extract_json_field() {
  local json="$1"
  local field="$2"
  if command_exists jq; then
    printf '%s' "$json" | jq -r --arg f "$field" '.[$f] // empty'
  elif command_exists python3; then
    printf '%s' "$json" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get(sys.argv[1],"") or "")' "$field"
  else
    printf '%s' "$json" | sed -n "s/.*\"${field}\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" | head -n 1
  fi
}

extract_sha256sums_url() {
  local json="$1"
  if command_exists jq; then
    printf '%s' "$json" | jq -r '.assets[]? | select(.name=="SHA256SUMS") | .browser_download_url' | head -n 1
  elif command_exists python3; then
    printf '%s' "$json" | python3 -c '
import json, sys
d = json.load(sys.stdin)
for a in d.get("assets", []):
    if a.get("name") == "SHA256SUMS":
        print(a.get("browser_download_url", ""))
        break
'
  else
    printf '%s' "$json" | grep -oE 'https://[^"]+SHA256SUMS' | head -n 1 || true
  fi
}

fetch_release() {
  local tag="$1"
  local dest_dir="$2"

  if ! command_exists curl; then
    log_error "'curl' is required to download releases. Install curl or use --source-dir."
    exit 1
  fi
  if ! command_exists tar; then
    log_error "'tar' is required to extract releases. Install tar or use --source-dir."
    exit 1
  fi

  local api_url="${GITHUB_API_BASE}/releases/latest"
  if [ -n "$tag" ]; then
    api_url="${GITHUB_API_BASE}/releases/tags/${tag}"
  fi

  log_info "Fetching release metadata from ${api_url}..."
  local release_json=""
  if ! release_json="$(curl -fsSL -m 15 --retry 3 "$api_url")"; then
    log_error "Failed to fetch release metadata from GitHub (${api_url})."
    exit 1
  fi

  local release_tag=""
  local tarball_url=""
  local sums_url=""
  release_tag="$(extract_json_field "$release_json" "tag_name")"
  tarball_url="$(extract_json_field "$release_json" "tarball_url")"
  sums_url="$(extract_sha256sums_url "$release_json")"

  if [ -z "$tarball_url" ]; then
    log_error "Could not determine release archive URL from GitHub API response."
    exit 1
  fi

  log_info "Downloading ${REPO_NAME} ${release_tag:-requested}..."
  local archive_path="${TMP_DIR}/release.tar.gz"
  if ! curl -fsSL -m 60 --retry 3 -o "$archive_path" "$tarball_url"; then
    log_error "Failed to download release archive from ${tarball_url}."
    exit 1
  fi

  mkdir -p "$dest_dir"
  if ! tar -xzf "$archive_path" -C "$dest_dir" --strip-components=1; then
    log_error "Failed to extract release archive."
    exit 1
  fi

  if [ -n "$sums_url" ] && command_exists sha256sum; then
    local sums_path="${TMP_DIR}/SHA256SUMS"
    if ! curl -fsSL -m 15 --retry 3 -o "$sums_path" "$sums_url"; then
      log_error "SHA256SUMS was listed on the release (${sums_url}) but could not be downloaded. Aborting installation."
      exit 1
    fi
    log_info "Verifying release checksums..."
    if ! (cd "$dest_dir" && sha256sum -c "$sums_path"); then
      log_error "Checksum verification failed! Aborting installation."
      exit 1
    fi
  fi
}

backup_file() {
  local src="$1"
  local old_ver="$2"
  local backup_path="${src}.bak.${old_ver}"
  if [ -e "$backup_path" ]; then
    backup_path="${backup_path}.$(date +%Y%m%d%H%M%S)"
  fi
  cp -p "$src" "$backup_path"
  printf '%s\n' "$backup_path"
}

validate_source_dir() {
  local dir="$1"
  if [ ! -d "$dir" ]; then
    log_error "Source directory does not exist: ${dir}"
    exit 1
  fi
  local required=("snapraid-aio-script.sh" "script-config.conf" "version")
  local f
  for f in "${required[@]}"; do
    if [ ! -f "${dir}/${f}" ]; then
      log_error "Source directory is missing required file: ${dir}/${f}"
      exit 1
    fi
  done
  if ! bash -n "${dir}/snapraid-aio-script.sh"; then
    log_error "Syntax check failed for ${dir}/snapraid-aio-script.sh. Aborting."
    exit 1
  fi
}

print_migration_summary() {
  local target_conf="$1"
  log_info "  Config:  ${#MIGRATED_KEYS[@]} settings migrated, ${#ADDED_KEYS[@]} new option(s) added (kept at default)"

  if [ "${#ADDED_KEYS[@]}" -gt 0 ]; then
    log_info ""
    log_info "New options (review in ${target_conf}):"
    local item
    for item in "${ADDED_KEYS[@]}"; do
      log_info "  - ${item}"
    done
  fi

  if [ "${#UNKNOWN_KEYS[@]}" -gt 0 ]; then
    log_info ""
    log_warn "Unrecognized options from old config were NOT copied (preserved in backup):"
    local ukey
    for ukey in "${UNKNOWN_KEYS[@]}"; do
      log_warn "  - ${ukey}"
    done
  fi
}

install_fresh() {
  local src_dir="$1"
  local target_dir="$2"
  local new_ver="$3"

  if $DRY_RUN; then
    log_info "[DRY RUN] Would perform fresh install of version ${new_ver} into ${target_dir}"
    return 0
  fi

  mkdir -p "$target_dir"
  install -m 0755 "${src_dir}/snapraid-aio-script.sh" "${target_dir}/snapraid-aio-script.sh"
  install -m 0640 "${src_dir}/script-config.conf" "${target_dir}/script-config.conf"
  install -m 0644 "${src_dir}/version" "${target_dir}/version"
  if [ -f "${src_dir}/LICENSE" ]; then
    install -m 0644 "${src_dir}/LICENSE" "${target_dir}/LICENSE"
  fi

  log_info "Installed snapraid-aio-script ${new_ver} to ${target_dir}"
  log_info ""
  log_info "Next steps:"
  log_info "  1. Edit ${target_dir}/script-config.conf"
  log_info "  2. If starting with a new array, run 'snapraid sync' manually once"
  log_info "  3. Validate your setup: ${target_dir}/snapraid-aio-script.sh --dry-run"
  log_info "  4. Schedule a daily cron/OMV task running ${target_dir}/snapraid-aio-script.sh"
}

install_upgrade() {
  local src_dir="$1"
  local target_dir="$2"
  local new_ver="$3"

  local target_script="${target_dir}/snapraid-aio-script.sh"
  local target_conf="${target_dir}/script-config.conf"
  local legacy_conf="${target_dir}/script-config.sh"
  local old_conf_path=""
  local is_legacy_conf=false

  if [ -f "$target_conf" ]; then
    old_conf_path="$target_conf"
  elif [ -f "$legacy_conf" ]; then
    old_conf_path="$legacy_conf"
    is_legacy_conf=true
  fi

  local old_script_ver=""
  local old_conf_ver=""
  old_script_ver="$(read_assigned_version "$target_script" "SNAPSCRIPTVERSION")"
  old_conf_ver="$(read_assigned_version "${old_conf_path:-$target_conf}" "CONFIG_VERSION")"

  if ! $CONFIG_ONLY && ! $FORCE && ! $is_legacy_conf && [ "$old_script_ver" = "$new_ver" ] && [ "$old_conf_ver" = "$new_ver" ]; then
    log_info "snapraid-aio-script ${new_ver} is already installed in ${target_dir}. Use --force to reinstall."
    return 0
  fi

  local merged_conf="${TMP_DIR}/script-config.conf.merged"
  if [ -n "$old_conf_path" ]; then
    migrate_config "$old_conf_path" "${src_dir}/script-config.conf" "$merged_conf"
    if ! bash -n "$merged_conf"; then
      log_error "Syntax check failed for migrated config file. Aborting without modifying ${target_dir}."
      exit 1
    fi
  else
    MIGRATED_KEYS=()
    ADDED_KEYS=()
    UNKNOWN_KEYS=()
    cp "${src_dir}/script-config.conf" "$merged_conf"
  fi

  local display_old_ver="$old_script_ver"
  if [ "$display_old_ver" = "unknown" ] && [ "$old_conf_ver" != "unknown" ]; then
    display_old_ver="$old_conf_ver"
  fi

  if $DRY_RUN; then
    if $CONFIG_ONLY; then
      log_info "[DRY RUN] Would migrate config ${old_conf_ver} -> ${new_ver} in ${target_dir}"
    else
      log_info "[DRY RUN] Would upgrade snapraid-aio-script ${display_old_ver} -> ${new_ver} in ${target_dir}"
    fi
    print_migration_summary "$target_conf"
    return 0
  fi

  local conf_backup=""
  local script_backup=""
  local conf_mode="0640"

  if [ -n "$old_conf_path" ]; then
    conf_mode="$(stat -c '%a' "$old_conf_path" 2>/dev/null || printf '0640')"
    conf_backup="$(backup_file "$old_conf_path" "$old_conf_ver")"
  fi

  if ! $CONFIG_ONLY && [ -f "$target_script" ]; then
    script_backup="$(backup_file "$target_script" "$old_script_ver")"
  fi

  if ! $CONFIG_ONLY; then
    install -m 0755 "${src_dir}/snapraid-aio-script.sh" "${target_dir}/snapraid-aio-script.sh"
    install -m 0644 "${src_dir}/version" "${target_dir}/version"
    if [ -f "${src_dir}/LICENSE" ]; then
      install -m 0644 "${src_dir}/LICENSE" "${target_dir}/LICENSE"
    fi
  fi

  install -m "$conf_mode" "$merged_conf" "$target_conf"
  if $is_legacy_conf; then
    rm -f "$legacy_conf"
  fi

  if $CONFIG_ONLY; then
    log_info "Config migration complete: ${old_conf_ver} -> ${new_ver}"
  else
    log_info "Upgrade complete: ${display_old_ver} -> ${new_ver}"
  fi
  log_info "  Target:  ${target_dir}"
  if [ -n "$script_backup" ]; then
    log_info "  Backup:  ${script_backup}"
  fi
  if [ -n "$conf_backup" ]; then
    log_info "  Backup:  ${conf_backup}"
  fi
  print_migration_summary "$target_conf"
}

main() {
  parse_args "$@"

  if ! $TARGET_DIR_EXPLICIT; then
    TARGET_DIR="$(detect_target_dir)"
  fi

  if ! $DRY_RUN; then
    check_target_writable "$TARGET_DIR"
  fi

  check_not_package_managed "${TARGET_DIR}/snapraid-aio-script.sh"

  TMP_DIR="$(mktemp -d)"

  local src_dir=""
  if [ -n "$SOURCE_DIR" ]; then
    src_dir="$SOURCE_DIR"
  else
    src_dir="${TMP_DIR}/src"
    fetch_release "$REQUESTED_VERSION" "$src_dir"
  fi

  validate_source_dir "$src_dir"

  local new_ver=""
  new_ver="$(strip_cr "$(head -n 1 "${src_dir}/version")")"

  if $CONFIG_ONLY; then
    if [ ! -f "${TARGET_DIR}/script-config.conf" ] && [ ! -f "${TARGET_DIR}/script-config.sh" ]; then
      log_error "--config-only specified, but no existing script-config.conf (or legacy script-config.sh) found in ${TARGET_DIR}."
      exit 1
    fi
    install_upgrade "$src_dir" "$TARGET_DIR" "$new_ver"
  elif [ -f "${TARGET_DIR}/snapraid-aio-script.sh" ] || [ -f "${TARGET_DIR}/script-config.conf" ] || [ -f "${TARGET_DIR}/script-config.sh" ]; then
    install_upgrade "$src_dir" "$TARGET_DIR" "$new_ver"
  else
    install_fresh "$src_dir" "$TARGET_DIR" "$new_ver"
  fi
}

if [[ -z "${BASH_SOURCE[0]:-}" || "${BASH_SOURCE[0]:-}" == "${0:-}" ]]; then
  main "$@"
fi
