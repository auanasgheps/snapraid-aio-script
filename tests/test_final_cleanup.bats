#!/usr/bin/env bats

source "$(realpath "$(dirname "$BATS_TEST_FILENAME")")/helpers/load_functions.bash"

@test "final_cleanup: EXIT trap preserves exit code 0 in non-interactive shell" {
  run bash -c '
    source "'"$(realpath "$(dirname "$BATS_TEST_FILENAME")")/helpers/load_functions.bash"'"
    MANAGE_SERVICES=0
    trap final_cleanup INT EXIT
    exit 0
  '
  [ "$status" -eq 0 ]
}

@test "final_cleanup: EXIT trap preserves exit code 1 in non-interactive shell" {
  run bash -c '
    source "'"$(realpath "$(dirname "$BATS_TEST_FILENAME")")/helpers/load_functions.bash"'"
    MANAGE_SERVICES=0
    trap final_cleanup INT EXIT
    exit 1
  '
  [ "$status" -eq 1 ]
}

@test "final_cleanup: EXIT trap resumes services and preserves exit code when MANAGE_SERVICES=1" {
  run bash -c '
    source "'"$(realpath "$(dirname "$BATS_TEST_FILENAME")")/helpers/load_functions.bash"'"
    MANAGE_SERVICES=1
    SERVICES_STOPPED=1
    resume_services() { echo "SERVICES_RESUMED"; SERVICES_STOPPED=0; }
    trap final_cleanup INT EXIT
    exit 0
  '
  [ "$status" -eq 0 ]
  [[ "$output" =~ "SERVICES_RESUMED" ]]
}
