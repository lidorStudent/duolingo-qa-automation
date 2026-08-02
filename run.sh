#!/usr/bin/env bash
#
# Single entry point for the suite. On a machine with nothing but Java it will install the Android
# tooling, create and boot an emulator, install Duolingo, run the flows and write a JUnit report.
#
# It is deliberately idempotent. Every provisioning step checks whether its work is already done, so
# running this twenty times in a row costs twenty seconds of checks rather than twenty reinstalls.
# That matters because during development you re-run this constantly.

set -euo pipefail

SCRIPTS_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")/scripts" && pwd)"
source "${SCRIPTS_DIRECTORY}/lib.sh"
source "${SCRIPTS_DIRECTORY}/android_sdk.sh"
source "${SCRIPTS_DIRECTORY}/emulator.sh"
source "${SCRIPTS_DIRECTORY}/app.sh"

RUN_HEADLESS=0
RECORD_SCREEN=0
SHUTDOWN_EMULATOR_WHEN_DONE=0
SELECTED_FLOW=""

print_usage() {
  cat <<'USAGE'
Usage: ./run.sh [options]

  --flow <fragment>     Run a single flow whose filename contains <fragment>
  --headless            Boot the emulator without a window (CI mode)
  --record              Record the screen while the suite runs
  --shutdown            Stop the emulator when the run finishes
  --help                Show this message

With no options the script provisions everything it needs and runs the full suite.
USAGE
}

while (( $# > 0 )); do
  case "$1" in
    --flow)      SELECTED_FLOW="$2"; shift 2 ;;
    --headless)  RUN_HEADLESS=1; shift ;;
    --record)    RECORD_SCREEN=1; shift ;;
    --shutdown)  SHUTDOWN_EMULATOR_WHEN_DONE=1; shift ;;
    --help|-h)   print_usage; exit 0 ;;
    *)           print_usage; fail_with_message "Unknown option: $1" ;;
  esac
done
export RUN_HEADLESS

REPORT_DIRECTORY="${ARTIFACTS_DIRECTORY}/report"
SCREENSHOT_DIRECTORY="${ARTIFACTS_DIRECTORY}/screenshots"
MAESTRO_DEBUG_DIRECTORY="${ARTIFACTS_DIRECTORY}/maestro"
JUNIT_REPORT_PATH="${REPORT_DIRECTORY}/junit.xml"

# Wiped at the start of every run so that what you are looking at afterwards is always this run's
# evidence. Stale screenshots from a previous green run are worse than no screenshots at all.
prepare_artifact_directories() {
  rm -rf "${MAESTRO_DEBUG_DIRECTORY}" "${SCREENSHOT_DIRECTORY}"
  mkdir -p "${REPORT_DIRECTORY}" "${SCREENSHOT_DIRECTORY}" "${MAESTRO_DEBUG_DIRECTORY}"
}

# Maestro writes two kinds of image: a screenshot after every single command, and the ones the flows
# ask for by name. Only the named ones are worth surfacing, so match on the takeScreenshot folder
# rather than on *.png.
collect_screenshots() {
  find "${MAESTRO_DEBUG_DIRECTORY}" -path '*/takeScreenshot/*.png' -exec cp {} "${SCREENSHOT_DIRECTORY}/" \; 2>/dev/null || true
}

resolve_test_target() {
  if [[ -z "${SELECTED_FLOW}" ]]; then
    echo "${REPOSITORY_ROOT}/tests"
    return
  fi
  local match
  match="$(find "${REPOSITORY_ROOT}/tests/flows" -name "*${SELECTED_FLOW}*.yaml" | head -1)"
  [[ -n "${match}" ]] || fail_with_message "No flow matches '${SELECTED_FLOW}'"
  echo "${match}"
}

summarise_run() {
  local exit_code="$1"
  echo
  if (( exit_code == 0 )); then
    log_success "All flows passed"
  else
    log_error "Some flows failed. See ${MAESTRO_DEBUG_DIRECTORY} for the view hierarchy and screenshots at the point of failure."
  fi
  echo "  report      ${JUNIT_REPORT_PATH}"
  echo "  screenshots ${SCREENSHOT_DIRECTORY}"
  if (( RECORD_SCREEN == 1 )); then
    echo "  video       ${ARTIFACTS_DIRECTORY}/video"
  fi
  return "${exit_code}"
}

main() {
  prepare_artifact_directories

  provision_android_tooling
  create_avd_if_missing
  start_emulator_if_not_running
  stabilise_device_for_testing

  # Flow 02 puts the device into airplane mode. If it ever dies mid-flight the device stays offline
  # and every later run fails for a reason that has nothing to do with the app, so reset it up front
  # as well as afterwards.
  restore_network_connectivity
  provision_app_under_test

  local test_target
  test_target="$(resolve_test_target)"

  log_step "Running $(basename "${test_target}")"
  if (( RECORD_SCREEN == 1 )); then
    start_screen_recording
  fi

  # The exit code is captured rather than allowed to kill the script, because the artifacts are most
  # valuable precisely when the run failed. Collect everything first, report the verdict last.
  local maestro_exit_code=0
  "${MAESTRO}" --device "${DEVICE_SERIAL}" test "${test_target}" \
    --format junit \
    --output "${JUNIT_REPORT_PATH}" \
    --debug-output "${MAESTRO_DEBUG_DIRECTORY}" || maestro_exit_code=$?

  collect_screenshots
  if (( RECORD_SCREEN == 1 )); then
    stop_screen_recording
  fi
  restore_network_connectivity
  if (( SHUTDOWN_EMULATOR_WHEN_DONE == 1 )); then
    shutdown_emulator
  fi

  summarise_run "${maestro_exit_code}"
}

main "$@"
