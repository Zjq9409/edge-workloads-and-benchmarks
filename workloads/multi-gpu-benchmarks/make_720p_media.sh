#!/bin/bash
# SPDX-FileCopyrightText: (C) 2026 Intel Corporation
# SPDX-License-Identifier: Apache-2.0

# Transcode a source mp4 to 720p H.265 on the GPU (DL Streamer container) and
# loop it so long benchmark runs do not reach end-of-stream.
# Output: collateral/media/hevc/<name>.h265

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SOURCE="${REPO_ROOT}/tools/media-downloader/media/mp4/bears.mp4"
FPS=25
BITRATE=1500   # kbps
LOOPS=100
NAME=""
IMAGE="${IMAGE:-intel/dlstreamer:weekly-2026.3-20261127-ubuntu24}"

usage() {
    cat <<USAGE
Usage: $0 [-s <source.mp4>] [-f <fps>] [-b <bitrate_kbps>] [-l <loops>] [-o <name>]

  -s  Source mp4 (default: tools/media-downloader/media/mp4/bears.mp4)
  -f  Output frame rate (default: ${FPS})
  -b  H.265 bitrate in kbps (default: ${BITRATE})
  -l  Times the clip is repeated in the output file (default: ${LOOPS})
  -o  Output name without extension (default: <source>_720p<fps>)

The image can be changed with the IMAGE environment variable.
USAGE
}

while getopts "s:f:b:l:o:h" opt; do
    case "${opt}" in
        s) SOURCE="${OPTARG}" ;;
        f) FPS="${OPTARG}" ;;
        b) BITRATE="${OPTARG}" ;;
        l) LOOPS="${OPTARG}" ;;
        o) NAME="${OPTARG}" ;;
        h) usage; exit 0 ;;
        *) usage; exit 1 ;;
    esac
done

[[ "${FPS}" =~ ^[1-9][0-9]*$ && "${BITRATE}" =~ ^[1-9][0-9]*$ && "${LOOPS}" =~ ^[1-9][0-9]*$ ]] \
    || { echo "[ERROR] -f, -b and -l must be positive integers"; exit 1; }
[[ -f "${SOURCE}" ]] || { echo "[ERROR] Source not found: ${SOURCE}"; exit 1; }
[[ -d /dev/dri ]] || { echo "[ERROR] /dev/dri not found; VA-API transcode needs a GPU"; exit 1; }

SOURCE="$(realpath "${SOURCE}")"
NAME="${NAME:-$(basename "${SOURCE%.*}")_720p${FPS}}"
OUT_DIR="${REPO_ROOT}/collateral/media/hevc"
mkdir -p "${OUT_DIR}"
TMP="${OUT_DIR}/.${NAME}.once.h265"
OUT="${OUT_DIR}/${NAME}.h265"

DOCKER=(docker run --rm --init --user "$(id -u):$(id -g)" --device /dev/dri
    -v "$(dirname "${SOURCE}")":/mnt/src:ro -v "${OUT_DIR}":/mnt/out)
for n in /dev/dri/render*; do
    DOCKER+=(--group-add "$(stat -c '%g' "${n}")")
done

echo "[ Info ] Transcoding $(basename "${SOURCE}") to 1280x720 @ ${FPS} fps, ${BITRATE} kbps HEVC"
"${DOCKER[@]}" "${IMAGE}" gst-launch-1.0 \
    filesrc location="/mnt/src/$(basename "${SOURCE}")" ! \
    decodebin3 ! \
    videorate ! "video/x-raw,framerate=${FPS}/1" ! \
    vapostproc ! \
    capsfilter caps="video/x-raw(memory:VAMemory),pixel-aspect-ratio=1/1,width=1280,height=720,framerate=${FPS}/1" ! \
    vah265enc bitrate="${BITRATE}" b-frames=0 key-int-max=$((FPS * 2)) ! \
    h265parse ! \
    filesink location="/mnt/out/.${NAME}.once.h265" \
    2>&1 | grep -v -E '^\(gst-plugin-scanner:|libva info:|Redistribute latency|Got context from element' || true

[[ -s "${TMP}" ]] || { echo "[ERROR] Transcode failed; no output produced"; rm -f "${TMP}"; exit 1; }

: > "${OUT}.part"
for ((i = 0; i < LOOPS; i++)); do cat "${TMP}" >> "${OUT}.part"; done
mv "${OUT}.part" "${OUT}"
rm -f "${TMP}"
echo "[ Info ] Created ${OUT} ($(du -h "${OUT}" | cut -f1), clip repeated ${LOOPS}x)"
