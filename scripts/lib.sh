#!/usr/bin/env bash
#
# Shared paths, logging and small predicates. Sourced by every other script.

set -euo pipefail

REPOSITORY_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ARTIFACTS_DIRECTORY="${REPOSITORY_ROOT}/artifacts"
APPS_DIRECTORY="${REPOSITORY_ROOT}/apps"

source "${REPOSITORY_ROOT}/config/suite.env"

ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-$HOME/Library/Android/sdk}}"
ANDROID_HOME="${ANDROID_SDK_ROOT}"
ADB="${ANDROID_SDK_ROOT}/platform-tools/adb"
EMULATOR_BINARY="${ANDROID_SDK_ROOT}/emulator/emulator"
SDKMANAGER="${ANDROID_SDK_ROOT}/cmdline-tools/latest/bin/sdkmanager"
AVDMANAGER="${ANDROID_SDK_ROOT}/cmdline-tools/latest/bin/avdmanager"
MAESTRO="${HOME}/.maestro/bin/maestro"
DEVICE_SERIAL="emulator-${EMULATOR_ADB_PORT}"

export ANDROID_SDK_ROOT ANDROID_HOME

if [[ -t 1 ]]; then
  COLOUR_BLUE=$'\033[34m'; COLOUR_GREEN=$'\033[32m'; COLOUR_RED=$'\033[31m'
  COLOUR_YELLOW=$'\033[33m'; COLOUR_RESET=$'\033[0m'
else
  COLOUR_BLUE=""; COLOUR_GREEN=""; COLOUR_RED=""; COLOUR_YELLOW=""; COLOUR_RESET=""
fi

log_step()    { printf '%s==>%s %s\n' "${COLOUR_BLUE}"   "${COLOUR_RESET}" "$*"; }
log_success() { printf '%s  ok%s %s\n' "${COLOUR_GREEN}"  "${COLOUR_RESET}" "$*"; }
log_warning() { printf '%s warn%s %s\n' "${COLOUR_YELLOW}" "${COLOUR_RESET}" "$*"; }
log_error()   { printf '%s fail%s %s\n' "${COLOUR_RED}"   "${COLOUR_RESET}" "$*" >&2; }

fail_with_message() {
  log_error "$1"
  exit 1
}

# The system image has to match the host architecture or the emulator runs under translation and is
# unusably slow, so this is derived rather than hardcoded in the config file.
host_cpu_abi() {
  case "$(uname -m)" in
    arm64|aarch64) echo "arm64-v8a" ;;
    *)             echo "x86_64" ;;
  esac
}

android_system_image_package() {
  echo "system-images;android-${EMULATOR_ANDROID_API_LEVEL};google_apis;$(host_cpu_abi)"
}

wait_until_true() {
  local description="$1" timeout_seconds="$2"; shift 2
  local deadline=$((SECONDS + timeout_seconds))
  while (( SECONDS < deadline )); do
    if "$@" >/dev/null 2>&1; then
      return 0
    fi
    sleep 2
  done
  fail_with_message "Timed out after ${timeout_seconds}s waiting for: ${description}"
}

device_is_booted() {
  [[ "$("${ADB}" -s "${DEVICE_SERIAL}" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == "1" ]]
}

# The output is captured before grepping rather than piped into it. Under `set -o pipefail` a
# `grep -q` in a pipeline exits as soon as it matches, the writer upstream gets SIGPIPE, and the
# pipeline reports failure even though the pattern was found. That silently broke split detection in
# app.sh once already, so all three of these predicates avoid the shape entirely.
app_is_installed() {
  local installed_packages
  installed_packages="$("${ADB}" -s "${DEVICE_SERIAL}" shell pm list packages 2>/dev/null | tr -d '\r')"
  grep -q "^package:${APP_PACKAGE_NAME}$" <<<"${installed_packages}"
}
