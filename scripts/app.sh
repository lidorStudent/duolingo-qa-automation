#!/usr/bin/env bash
#
# Getting Duolingo onto the device.
#
# Play delivers Duolingo as a split App Bundle, so there is no single APK to install. The download
# is a zip holding a base APK plus per architecture, per density and per language splits, and only
# the ones matching the device may be installed together. Installing all of them fails, because the
# architecture splits conflict with each other.
#
# A local file in apps/ always wins over downloading. That keeps repeat runs fast and gives anyone
# without access to the mirror an obvious way to supply the app themselves.

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

BROWSER_USER_AGENT="Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
BUNDLE_ARCHIVE_PATH="${APPS_DIRECTORY}/${APP_PACKAGE_NAME}.apks"

locally_available_bundle() {
  find "${APPS_DIRECTORY}" -maxdepth 1 \( -name '*.apks' -o -name '*.xapk' -o -name '*.apk' \) -print -quit 2>/dev/null
}

download_app_bundle() {
  local download_page_url="https://apkcombo.com/${APP_DOWNLOAD_SLUG}/${APP_PACKAGE_NAME}/download/apk"
  local download_page redirect_link direct_url

  log_step "Downloading ${APP_DISPLAY_NAME} (${APP_PACKAGE_NAME})"
  download_page="$(curl --fail --silent --max-time 60 --user-agent "${BROWSER_USER_AGENT}" "${download_page_url}")" \
    || fail_with_message "Could not reach the APK mirror. Place an .apk/.apks/.xapk of ${APP_DISPLAY_NAME} in ./apps and re-run."

  redirect_link="$(printf '%s' "${download_page}" | grep -o '/r2?u=[^"]*' | head -1)"
  [[ -n "${redirect_link}" ]] || fail_with_message \
    "The APK mirror changed its page layout. Place an .apk/.apks/.xapk of ${APP_DISPLAY_NAME} in ./apps and re-run."

  direct_url="$(printf '%s' "${redirect_link#/r2?u=}" | perl -pe 's/%([0-9A-Fa-f]{2})/chr(hex($1))/ge')"

  mkdir -p "${APPS_DIRECTORY}"
  curl --fail --silent --location --max-time 900 --user-agent "${BROWSER_USER_AGENT}" \
    --output "${BUNDLE_ARCHIVE_PATH}" "${direct_url}" \
    || fail_with_message "Download failed. Place an .apk/.apks/.xapk of ${APP_DISPLAY_NAME} in ./apps and re-run."

  log_success "Downloaded $(du -h "${BUNDLE_ARCHIVE_PATH}" | cut -f1) to apps/"
  printf '%s' "${BUNDLE_ARCHIVE_PATH}"
}

# Density splits are named after buckets, not numbers, and a Pixel 6 reports 420 which belongs to
# the xxhdpi bucket. Reading the real value off the device means this still picks correctly if the
# AVD profile in the config file is ever changed.
device_density_bucket() {
  local density
  density="$("${ADB}" -s "${DEVICE_SERIAL}" shell wm density | grep -o '[0-9]\+' | head -1)"
  if   (( density <= 120 )); then echo "ldpi"
  elif (( density <= 160 )); then echo "mdpi"
  elif (( density <= 240 )); then echo "hdpi"
  elif (( density <= 320 )); then echo "xhdpi"
  elif (( density <= 480 )); then echo "xxhdpi"
  else                            echo "xxxhdpi"
  fi
}

device_cpu_abi() {
  "${ADB}" -s "${DEVICE_SERIAL}" shell getprop ro.product.cpu.abi | tr -d '\r'
}

install_split_bundle() {
  local bundle_path="$1"
  local extraction_directory="${ARTIFACTS_DIRECTORY}/apk-splits"
  local abi density_bucket splits_to_install=()

  abi="$(device_cpu_abi)"
  density_bucket="$(device_density_bucket)"
  log_step "Installing splits for abi=${abi} density=${density_bucket}"

  rm -rf "${extraction_directory}"
  mkdir -p "${extraction_directory}"
  unzip -q -o "${bundle_path}" '*.apk' -d "${extraction_directory}"

  # Mirrors name the base APK either after the package or plainly base.apk, so accept both.
  local base_split
  base_split="$(find "${extraction_directory}" -maxdepth 1 -name "${APP_PACKAGE_NAME}.apk" -o -maxdepth 1 -name 'base.apk' | head -1)"
  [[ -n "${base_split}" ]] || fail_with_message "No base APK inside ${bundle_path}"
  splits_to_install+=("${base_split}")

  local abi_split="${extraction_directory}/config.${abi//-/_}.apk"
  [[ -f "${abi_split}" ]] && splits_to_install+=("${abi_split}")

  local density_split="${extraction_directory}/config.${density_bucket}.apk"
  [[ -f "${density_split}" ]] && splits_to_install+=("${density_split}")

  "${ADB}" -s "${DEVICE_SERIAL}" install-multiple -r -g "${splits_to_install[@]}" >/dev/null \
    || fail_with_message "adb install-multiple failed for ${APP_PACKAGE_NAME}"
}

install_single_apk() {
  "${ADB}" -s "${DEVICE_SERIAL}" install -r -g "$1" >/dev/null \
    || fail_with_message "adb install failed for $1"
}

provision_app_under_test() {
  if app_is_installed; then
    log_success "${APP_DISPLAY_NAME} already installed on ${DEVICE_SERIAL}"
    return
  fi

  local bundle_path
  bundle_path="$(locally_available_bundle)"
  if [[ -z "${bundle_path}" ]]; then
    bundle_path="$(download_app_bundle | tail -1)"
  else
    log_success "Using local bundle $(basename "${bundle_path}")"
  fi

  # Listed into a variable first. Piping straight into `grep -q` under `set -o pipefail` reports the
  # pipeline as failed when grep exits early on a match, which sent every bundle down the single APK
  # path and produced a genuinely confusing install error.
  local archive_listing
  archive_listing="$(unzip -l "${bundle_path}" 2>/dev/null || true)"
  if grep -q 'config\..*\.apk' <<<"${archive_listing}"; then
    install_split_bundle "${bundle_path}"
  else
    install_single_apk "${bundle_path}"
  fi

  app_is_installed || fail_with_message "${APP_PACKAGE_NAME} is not present after installation"
  log_success "${APP_DISPLAY_NAME} installed"
}
