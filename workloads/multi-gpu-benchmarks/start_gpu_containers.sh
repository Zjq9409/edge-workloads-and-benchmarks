#!/bin/bash
# SPDX-FileCopyrightText: (C) 2026 Intel Corporation
# SPDX-License-Identifier: Apache-2.0

# Start one DL Streamer container per GPU. Inside every container the GPU is
# exposed as card0/renderD128, so each container sees exactly one GPU ("GPU.0").

set -euo pipefail

IMAGE="${IMAGE:-}"   # empty: pick the image per GPU from its PCI device ID

# Arc A-series (0x56a*) -> ubuntu22 image, Arc Pro B-series (0xe2*) -> ubuntu24 weekly image
image_for_render() {
    local id
    id="$(cat "/sys/class/drm/$(basename "$1")/device/device" 2>/dev/null || true)"
    case "${id}" in
        0x56a*) echo "intel/dlstreamer:2026.3.0-ubuntu22" ;;
        0xe2*) echo "intel/dlstreamer:weekly-2026.3-20261127-ubuntu24" ;;
        *) echo "intel/dlstreamer:2026.2.0-ubuntu24" ;;
    esac
}
MOUNT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
PREFIX="edge-workloads-benchmarks-GPU"
NUM_GPUS=""
GPU_LIST_ARG=""
REMOVE=false

usage() {
    cat <<USAGE
Usage: $0 [-n <num_gpus> | -L <gpu_list>] [-i <image>] [-m <mount_dir>] [-p <name_prefix>] [-r]

  -n  Number of GPUs to use, the first N (default: all render nodes found)
  -L  Comma separated GPU indexes to use, e.g. 1 or 0,2 (GPU.N is the Nth render node)
  -i  Container image (default: chosen per GPU: Arc Pro B-series ubuntu24 weekly, Arc A770 ubuntu22)
  -m  Host directory mounted at /home/dlstreamer/work (default: repository root)
  -p  Container name prefix (default: ${PREFIX}); containers are <prefix>0, <prefix>1, ...
  -r  Remove the containers instead of starting them
USAGE
}

while getopts "n:L:i:m:p:rh" opt; do
    case "${opt}" in
        n) NUM_GPUS="${OPTARG}" ;;
        L) GPU_LIST_ARG="${OPTARG}" ;;
        i) IMAGE="${OPTARG}" ;;
        m) MOUNT_DIR="${OPTARG}" ;;
        p) PREFIX="${OPTARG}" ;;
        r) REMOVE=true ;;
        h) usage; exit 0 ;;
        *) usage; exit 1 ;;
    esac
done

mapfile -t RENDER_NODES < <(ls /dev/dri/renderD* 2>/dev/null | sort -V)
[[ ${#RENDER_NODES[@]} -gt 0 ]] || { echo "[ERROR] No /dev/dri/renderD* found"; exit 1; }

source "$(dirname "$0")/gpu_select.sh"
select_gpus "${NUM_GPUS}" "${GPU_LIST_ARG}" || exit 1

for i in "${GPU_LIST[@]}"; do
    NAME="${PREFIX}${i}"
    if [[ "${REMOVE}" == true ]]; then
        docker rm -f "${NAME}" >/dev/null 2>&1 && echo "Removed ${NAME}"
        continue
    fi

    RENDER="${RENDER_NODES[i]}"
    CARD="$(ls "/sys/class/drm/$(basename "${RENDER}")/device/drm/" | grep '^card' | head -1)"
    [[ -n "${CARD}" ]] || { echo "[ERROR] No card node found for ${RENDER}"; exit 1; }

    docker rm -f "${NAME}" >/dev/null 2>&1 || true
    IMG="${IMAGE:-$(image_for_render "${RENDER}")}"
    docker run -idt --name "${NAME}" \
        --device="/dev/dri/${CARD}:/dev/dri/card0" \
        --device="${RENDER}:/dev/dri/renderD128" \
        --net=host -u root \
        -v "${MOUNT_DIR}":/home/dlstreamer/work \
        "${IMG}" /bin/bash >/dev/null
    echo "Started ${NAME} (${IMG}): ${CARD} + $(basename "${RENDER}") -> card0 + renderD128"
done
