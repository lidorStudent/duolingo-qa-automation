#!/usr/bin/env bash
#
# Creating, booting and settling the emulator, plus screen recording.
#
# The suite uses its own dedicated AVD rather than whatever the developer happens to have lying
# around. A known device profile, API level and density is the difference between a reproducible
# suite and one that behaves differently on every machine.

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

EMULATOR_PID_FILE="${ARTIFACTS_DIRECTORY}/emulator.pid"

avd_exists() {
  local available_avds
  available_avds="$("${EMULATOR_BINARY}" -list-avds 2>/dev/null || true)"
  grep -qx "${EMULATOR_AVD_NAME}" <<<"${available_avds}"
}

create_avd_if_missing() {
  if avd_exists; then
    log_success "AVD ${EMULATOR_AVD_NAME} exists"
    return
  fi
  log_step "Creating AVD ${EMULATOR_AVD_NAME}"
  echo "no" | "${AVDMANAGER}" create avd \
    --name "${EMULATOR_AVD_NAME}" \
    --package "$(android_system_image_package)" \
    --device "${EMULATOR_DEVICE_PROFILE}" \
    --force >/dev/null
  log_success "AVD created"
}

start_emulator_if_not_running() {
  if device_is_booted; then
    log_success "Emulator already running on ${DEVICE_SERIAL}"
    return
  fi

  # Software rendering (swiftshader) crashed the emulator process partway through a run on Apple
  # Silicon, so both modes use real GPU acceleration. Headless still uses the host GPU, it just does
  # not open a window.
  local graphics_mode="auto" window_flag=""
  if [[ "${RUN_HEADLESS:-0}" == "1" ]]; then
    graphics_mode="host"
    window_flag="-no-window"
  fi

  log_step "Booting ${EMULATOR_AVD_NAME} (headless=${RUN_HEADLESS:-0})"
  mkdir -p "${ARTIFACTS_DIRECTORY}"
  nohup "${EMULATOR_BINARY}" -avd "${EMULATOR_AVD_NAME}" \
    -port "${EMULATOR_ADB_PORT}" \
    -gpu "${graphics_mode}" ${window_flag} \
    -no-audio -no-boot-anim -no-snapshot \
    -netdelay none -netspeed full \
    >"${ARTIFACTS_DIRECTORY}/emulator.log" 2>&1 &
  echo $! >"${EMULATOR_PID_FILE}"

  "${ADB}" start-server >/dev/null 2>&1 || true
  wait_until_true "emulator boot" "${EMULATOR_BOOT_TIMEOUT_SECONDS}" device_is_booted
  log_success "Emulator booted"
}

# Animations are the single biggest source of element-not-found flakiness in mobile automation. A
# view exists in the hierarchy while it is still fading in, so a test can find it and tap a position
# it has not yet moved to. Turning the three scales to zero removes that class of failure outright,
# and is worth more than any amount of tuning waits.
stabilise_device_for_testing() {
  log_step "Applying deterministic device settings"
  local device_shell=("${ADB}" -s "${DEVICE_SERIAL}" shell)
  "${device_shell[@]}" settings put global window_animation_scale 0
  "${device_shell[@]}" settings put global transition_animation_scale 0
  "${device_shell[@]}" settings put global animator_duration_scale 0
  "${device_shell[@]}" settings put secure long_press_timeout 1500
  "${device_shell[@]}" svc power stayon true
  "${device_shell[@]}" wm dismiss-keyguard >/dev/null 2>&1 || true
  log_success "Animations disabled, screen kept awake"
}

restore_network_connectivity() {
  "${ADB}" -s "${DEVICE_SERIAL}" shell cmd connectivity airplane-mode disable >/dev/null 2>&1 || true
  "${ADB}" -s "${DEVICE_SERIAL}" shell svc wifi enable >/dev/null 2>&1 || true
  "${ADB}" -s "${DEVICE_SERIAL}" shell svc data enable >/dev/null 2>&1 || true
}

RECORDING_FLAG_FILE="${ARTIFACTS_DIRECTORY}/.recording"

# Recorded in back to back chunks rather than one long file. Older Android versions cap screenrecord
# at three minutes, and while API 34 accepts a longer limit, chunking keeps this working on any
# device and means a crash mid-run costs one chunk instead of the whole recording.
start_screen_recording() {
  mkdir -p "${ARTIFACTS_DIRECTORY}/video"
  rm -f "${ARTIFACTS_DIRECTORY}/video"/*.mp4
  touch "${RECORDING_FLAG_FILE}"
  (
    local chunk_index=0
    while [[ -f "${RECORDING_FLAG_FILE}" ]]; do
      "${ADB}" -s "${DEVICE_SERIAL}" shell screenrecord \
        --time-limit "${SCREEN_RECORDING_SECONDS_PER_FLOW}" \
        --bit-rate 3000000 \
        "/sdcard/run-$(printf '%02d' "${chunk_index}").mp4" >/dev/null 2>&1 || true
      chunk_index=$((chunk_index + 1))
    done
  ) &
  SCREEN_RECORDING_PID=$!
  log_success "Screen recording started"
}

stop_screen_recording() {
  [[ -n "${SCREEN_RECORDING_PID:-}" ]] || return 0
  rm -f "${RECORDING_FLAG_FILE}"
  "${ADB}" -s "${DEVICE_SERIAL}" shell pkill -SIGINT screenrecord >/dev/null 2>&1 || true
  wait "${SCREEN_RECORDING_PID}" 2>/dev/null || true
  sleep 3
  for remote_chunk in $("${ADB}" -s "${DEVICE_SERIAL}" shell ls /sdcard/run-*.mp4 2>/dev/null | tr -d '\r'); do
    "${ADB}" -s "${DEVICE_SERIAL}" pull "${remote_chunk}" "${ARTIFACTS_DIRECTORY}/video/" >/dev/null 2>&1 || true
    "${ADB}" -s "${DEVICE_SERIAL}" shell rm -f "${remote_chunk}" >/dev/null 2>&1 || true
  done
  unset SCREEN_RECORDING_PID
  join_recording_chunks
  log_success "Screen recording saved to artifacts/video"
}

# One file is far more useful than eight when the point is to show someone the run. ffmpeg is not a
# dependency of this suite though, so when it is missing the numbered chunks are left as they are.
join_recording_chunks() {
  local video_directory="${ARTIFACTS_DIRECTORY}/video"
  local chunk_count
  chunk_count="$(find "${video_directory}" -name 'run-*.mp4' | wc -l | tr -d ' ')"
  (( chunk_count > 1 )) || return 0
  command -v ffmpeg >/dev/null 2>&1 || return 0

  local chunk_list="${video_directory}/chunks.txt"
  : >"${chunk_list}"
  for chunk in $(find "${video_directory}" -name 'run-*.mp4' | sort); do
    printf "file '%s'\n" "${chunk}" >>"${chunk_list}"
  done

  if ffmpeg -nostdin -loglevel error -f concat -safe 0 -i "${chunk_list}" \
       -c copy "${video_directory}/full-run.mp4" 2>/dev/null; then
    rm -f "${video_directory}"/run-*.mp4
  fi
  rm -f "${chunk_list}"
}

shutdown_emulator() {
  [[ -f "${EMULATOR_PID_FILE}" ]] || return 0
  log_step "Shutting down emulator"
  "${ADB}" -s "${DEVICE_SERIAL}" emu kill >/dev/null 2>&1 || true
  rm -f "${EMULATOR_PID_FILE}"
}
