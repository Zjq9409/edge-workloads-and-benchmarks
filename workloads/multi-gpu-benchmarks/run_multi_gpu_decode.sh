#!/bin/bash
# SPDX-FileCopyrightText: (C) 2026 Intel Corporation
# SPDX-License-Identifier: Apache-2.0

# Create one container per detected GPU, run the decode benchmark on all GPUs
# concurrently, and report per-GPU and total throughput.

set -euo pipefail

BASEDIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "${BASEDIR}/../.." && pwd)"
PREFIX="edge-workloads-benchmarks-GPU"
MEDIA="bears_720p25.h265"
STREAMS=8
DURATION=60
KEEP=false
USE_EXISTING=false
GPU_LIST_ARG=""
TARGET_FPS=25

usage() {
    cat <<USAGE
Usage: $0 [-G <gpu_list>] [-f <target_fps>] [-m <media_file>] [-n <streams_per_gpu>] [-i <seconds>] [-k] [-u] [-c <prefix>]

  -G  Comma separated GPU indexes to use, e.g. 1 or 0,2 (default: all; GPU.N is the Nth render node)
  -f  Per-stream target fps for the stream density estimate (default: 25)
  -m  Media file under collateral/media/<codec>/ (default: ${MEDIA})
  -n  Decode streams per GPU (default: ${STREAMS})
  -i  Duration in seconds (default: ${DURATION})
  -k  Keep the containers after the run
  -u  Use existing running containers <prefix><N>; they are not created or removed
  -c  Container name prefix (default: ${PREFIX})
USAGE
}

while getopts "G:f:m:n:i:kuc:h" opt; do
    case "${opt}" in
        G) GPU_LIST_ARG="${OPTARG}" ;;
        f) TARGET_FPS="${OPTARG}" ;;
        m) MEDIA="${OPTARG}" ;;
        n) STREAMS="${OPTARG}" ;;
        i) DURATION="${OPTARG}" ;;
        k) KEEP=true ;;
        u) USE_EXISTING=true ;;
        c) PREFIX="${OPTARG}" ;;
        h) usage; exit 0 ;;
        *) usage; exit 1 ;;
    esac
done

[[ "${STREAMS}" =~ ^[1-9][0-9]*$ && "${DURATION}" =~ ^[1-9][0-9]*$ && "${TARGET_FPS}" =~ ^[1-9][0-9]*$ ]] || { echo "[ERROR] -n, -i and -f must be positive integers"; exit 1; }

case "${MEDIA##*.}" in
    h265) CODEC_DIR="hevc" ;;
    h264) CODEC_DIR="avc" ;;
    *) echo "[ERROR] Unsupported media extension: ${MEDIA}"; exit 1 ;;
esac
MEDIA_PATH="${REPO_ROOT}/collateral/media/${CODEC_DIR}/${MEDIA}"
[[ -f "${MEDIA_PATH}" ]] || { echo "[ERROR] Media file not found: ${MEDIA_PATH} (create the 720p video with ./make_720p_media.sh)"; exit 1; }
CONTAINER_MEDIA="/home/dlstreamer/work/collateral/media/${CODEC_DIR}/${MEDIA}"

source "${BASEDIR}/gpu_select.sh"
select_gpus "${GPU_LIST_ARG}" || exit 1
NUM_GPUS=${#GPU_LIST[@]}
GPU_CSV="$(IFS=,; echo "${GPU_LIST[*]}")"

TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
RESULTS_DIR="${REPO_ROOT}/collateral/results/multi-gpu-benchmarks/decode_${TIMESTAMP}"
mkdir -p "${RESULTS_DIR}"

cleanup() {
    [[ "${KEEP}" == true || "${USE_EXISTING}" == true ]] || "${BASEDIR}/start_gpu_containers.sh" -G "${GPU_CSV}" -p "${PREFIX}" -r >/dev/null 2>&1 || true
}
trap cleanup EXIT

echo "[ Info ] GPUs: ${GPU_CSV} (${NUM_GPUS} of ${AVAILABLE_GPUS} detected)"
if [[ "${USE_EXISTING}" == true ]]; then
    require_containers "${PREFIX}" || exit 1
else
    "${BASEDIR}/start_gpu_containers.sh" -G "${GPU_CSV}" -p "${PREFIX}" -m "${REPO_ROOT}"
fi

PIPELINE=""
for _ in $(seq 1 "${STREAMS}"); do
    PIPELINE="${PIPELINE} filesrc location=${CONTAINER_MEDIA} ! parsebin ! decodebin3 ! gvafpscounter starting-frame=100 ! fakesink sync=false async=false"
done

echo "[ Info ] Media: ${MEDIA} | Streams per GPU: ${STREAMS} | Duration: ${DURATION}s"
PIDS=()
for i in "${GPU_LIST[@]}"; do
    # shellcheck disable=SC2086
    docker exec "${PREFIX}${i}" timeout --preserve-status "${DURATION}s" gst-launch-1.0 ${PIPELINE} \
        > "${RESULTS_DIR}/gpu${i}.log" 2>&1 &
    PIDS+=($!)
done
for pid in "${PIDS[@]}"; do wait "${pid}" || true; done

TOTAL=0
TOTAL_DENSITY=0
echo "GPU,Streams,Throughput (fps),Stream Density" > "${RESULTS_DIR}/summary.csv"
echo ""
echo "================="
echo "=    Summary    ="
echo "================="
for i in "${GPU_LIST[@]}"; do
    FPS=$(grep 'FpsCounter' "${RESULTS_DIR}/gpu${i}.log" | grep 'average' | tail -n1 | sed 's/.*total=//' | cut -d' ' -f1)
    if [[ "${FPS}" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
        TOTAL=$(awk -v a="${TOTAL}" -v b="${FPS}" 'BEGIN { printf("%.2f", a + b) }')
    else
        FPS="NA"
    fi
    DENSITY="NA"
    [[ "${FPS}" != "NA" ]] && DENSITY=$(awk -v t="${FPS}" -v f="${TARGET_FPS}" 'BEGIN { printf("%d", int(t / f)) }')
    TOTAL_DENSITY=$((TOTAL_DENSITY + ${DENSITY/NA/0}))
    echo "[ Info ] GPU.${i}: ${FPS} fps | max streams @${TARGET_FPS}fps: ${DENSITY}"
    echo "GPU.${i},${STREAMS},${FPS},${DENSITY}" >> "${RESULTS_DIR}/summary.csv"
done
echo "[ Info ] Total throughput (${NUM_GPUS} GPUs): ${TOTAL} fps"
echo "[ Info ] Total max decode streams @${TARGET_FPS}fps: ${TOTAL_DENSITY}"
echo "TOTAL,$((STREAMS * NUM_GPUS)),${TOTAL},${TOTAL_DENSITY}" >> "${RESULTS_DIR}/summary.csv"
echo "[ Info ] Results: ${RESULTS_DIR}"
