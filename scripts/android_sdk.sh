#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

COMMANDLINE_TOOLS_URL="https://dl.google.com/android/repository/commandlinetools-mac-11076708_latest.zip"

ensure_java_is_available() {
  command -v java >/dev/null 2>&1 || fail_with_message \
    "Java 11+ is required (Android command line tools and Maestro both need it). Install with: brew install --cask temurin"
  log_success "java $(java -version 2>&1 | head -1 | sed 's/.*"\(.*\)".*/\1/')"
}

ensure_command_line_tools_are_installed() {
  if [[ -x "${SDKMANAGER}" ]]; then
    log_success "Android command line tools present"
    return
  fi
  log_step "Installing Android command line tools into ${ANDROID_SDK_ROOT}"
  local download_directory
  download_directory="$(mktemp -d)"
  curl --fail --silent --location --output "${download_directory}/tools.zip" "${COMMANDLINE_TOOLS_URL}"
  unzip -q "${download_directory}/tools.zip" -d "${download_directory}"
  mkdir -p "${ANDROID_SDK_ROOT}/cmdline-tools"
  rm -rf "${ANDROID_SDK_ROOT}/cmdline-tools/latest"
  mv "${download_directory}/cmdline-tools" "${ANDROID_SDK_ROOT}/cmdline-tools/latest"
  rm -rf "${download_directory}"
  log_success "Android command line tools installed"
}

ensure_sdk_packages_are_installed() {
  local system_image_package required_packages missing_packages=()
  system_image_package="$(android_system_image_package)"
  required_packages=("platform-tools" "emulator" "${system_image_package}")

  for package in "${required_packages[@]}"; do
    local package_path="${ANDROID_SDK_ROOT}/${package//;//}"
    [[ "${package}" == "platform-tools" ]] && package_path="${ANDROID_SDK_ROOT}/platform-tools"
    [[ "${package}" == "emulator" ]] && package_path="${ANDROID_SDK_ROOT}/emulator"
    if [[ ! -d "${package_path}" ]]; then
      missing_packages+=("${package}")
    fi
  done

  if (( ${#missing_packages[@]} == 0 )); then
    log_success "SDK packages present (platform-tools, emulator, ${system_image_package})"
    return
  fi

  log_step "Installing SDK packages: ${missing_packages[*]}"
  yes | "${SDKMANAGER}" --licenses >/dev/null 2>&1 || true
  "${SDKMANAGER}" "${missing_packages[@]}" >/dev/null
  log_success "SDK packages installed"
}

ensure_maestro_is_installed() {
  if [[ -x "${MAESTRO}" ]]; then
    log_success "maestro $("${MAESTRO}" --version 2>/dev/null | tail -1)"
    return
  fi
  log_step "Installing Maestro"
  curl --fail --silent --location "https://get.maestro.mobile.dev" | bash >/dev/null
  [[ -x "${MAESTRO}" ]] || fail_with_message "Maestro installation failed"
  log_success "maestro $("${MAESTRO}" --version 2>/dev/null | tail -1)"
}

provision_android_tooling() {
  log_step "Checking host tooling"
  ensure_java_is_available
  ensure_command_line_tools_are_installed
  ensure_sdk_packages_are_installed
  ensure_maestro_is_installed
}
