#!/bin/bash
# SPDX-FileCopyrightText: (C) 2026 Intel Corporation
# SPDX-License-Identifier: Apache-2.0

# Run the OpenVINO benchmark_app on every selected GPU concurrently, one
# container per GPU, and report per-GPU and total inference throughput.

set -euo pipefail

BASEDIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "${BASEDIR}/../.." && pwd)"
PREFIX="edge-workloads-benchmarks-GPU"
MODEL="detection/yolov11n_640x640/INT8/yolo11n.xml"
BATCH=4
DURATION=60
MODE="throughput"
TARGET_FPS=25
KEEP=false
GPU_COUNT=""
GPU_LIST_ARG=""

usage() {
    cat <<USAGE
Usage: $0 [-G <num_gpus> | -L <gpu_list>] [-m <model.xml>] [-b <batch>] [-e <tput|latency>] [-i <seconds>] [-f <target_fps>] [-k]

  -G  Number of GPUs to use, the first N (default: all detected)
  -L  Comma separated GPU indexes to use, e.g. 1 or 0,2 (GPU.N is the Nth render node)
  -m  Model .xml, relative to collateral/models or a path inside this repository (default: ${MODEL})
  -b  Batch size (default: ${BATCH})
  -e  Inference mode: tput or latency (default: tput)
  -i  Duration in seconds (default: ${DURATION})
  -f  Per-stream target fps for the stream density estimate (default: ${TARGET_FPS})
  -k  Keep the containers after the run
USAGE
}

while getopts "G:L:m:b:e:i:f:kh" opt; do
    case "${opt}" in
        G) GPU_COUNT="${OPTARG}" ;;
        L) GPU_LIST_ARG="${OPTARG}" ;;
        m) MODEL="${OPTARG}" ;;
        b) BATCH="${OPTARG}" ;;
        e) case "${OPTARG}" in tput) MODE="throughput" ;; latency) MODE="latency" ;;
               *) echo "[ERROR] -e must be tput or latency"; exit 1 ;; esac ;;
        i) DURATION="${OPTARG}" ;;
        f) TARGET_FPS="${OPTARG}" ;;
        k) KEEP=true ;;
        h) usage; exit 0 ;;
        *) usage; exit 1 ;;
    esac
done

[[ "${BATCH}" =~ ^[1-9][0-9]*$ && "${DURATION}" =~ ^[1-9][0-9]*$ && "${TARGET_FPS}" =~ ^[1-9][0-9]*$ ]] \
    || { echo "[ERROR] -b, -i and -f must be positive integers"; exit 1; }

# Resolve the model to a host path, then to its path inside the container (repo root is mounted)
if [[ "${MODEL}" == /* ]]; then
    MODEL_HOST="${MODEL}"
else
    MODEL_HOST="${REPO_ROOT}/collateral/models/${MODEL}"
fi
[[ -f "${MODEL_HOST}" ]] || { echo "[ERROR] Model not found: ${MODEL_HOST} (run make collateral)"; exit 1; }
MODEL_HOST="$(realpath "${MODEL_HOST}")"
[[ "${MODEL_HOST}" == "${REPO_ROOT}/"* ]] || { echo "[ERROR] The model must be inside ${REPO_ROOT} so it is visible in the container"; exit 1; }
MODEL_CONTAINER="/home/dlstreamer/work/${MODEL_HOST#"${REPO_ROOT}/"}"

source "${BASEDIR}/gpu_select.sh"
select_gpus "${GPU_COUNT}" "${GPU_LIST_ARG}" || exit 1
NUM_GPUS=${#GPU_LIST[@]}
GPU_CSV="$(IFS=,; echo "${GPU_LIST[*]}")"

RUN_DIR="${REPO_ROOT}/collateral/results/multi-gpu-benchmarks/vision_$(date +%Y%m%d-%H%M%S)"
mkdir -p "${RUN_DIR}"

cleanup() {
    [[ "${KEEP}" == true ]] || "${BASEDIR}/start_gpu_containers.sh" -L "${GPU_CSV}" -p "${PREFIX}" -r >/dev/null 2>&1 || true
}
trap cleanup EXIT

echo "[ Info ] GPUs: ${GPU_CSV} (${NUM_GPUS} of ${AVAILABLE_GPUS} detected)"
"${BASEDIR}/start_gpu_containers.sh" -L "${GPU_CSV}" -p "${PREFIX}" -m "${REPO_ROOT}"

echo "[ Info ] Model: ${MODEL} | Batch: ${BATCH} | Mode: ${MODE} | Duration: ${DURATION}s"
PIDS=()
for i in "${GPU_LIST[@]}"; do
    # Inside its container every GPU is GPU.0; benchmark_app is the OpenVINO Python entry point
    docker exec "${PREFIX}${i}" python3 -c 'import sys; from openvino.tools.benchmark.main import main; sys.exit(main())' \
        -m "${MODEL_CONTAINER}" -d GPU.0 -hint "${MODE}" -b "${BATCH}" -t "${DURATION}" \
        > "${RUN_DIR}/gpu${i}.log" 2>&1 &
    PIDS+=($!)
done
FAILED=0
for pid in "${PIDS[@]}"; do wait "${pid}" || FAILED=$((FAILED + 1)); done

TOTAL=0
echo "GPU,Throughput (fps),Median Latency (ms)" > "${RUN_DIR}/summary.csv"
echo ""
echo "================="
echo "=    Summary    ="
echo "================="
for i in "${GPU_LIST[@]}"; do
    FPS=$(grep -oP 'Throughput:\s+\K[\d.]+' "${RUN_DIR}/gpu${i}.log" | tail -n1 || true)
    # benchmark_app prints the median latency in ms or us
    LAT=$(grep -oP 'Median:\s+\K[\d.]+\s+\w+' "${RUN_DIR}/gpu${i}.log" | tail -n1 \
        | awk '{ if ($2 == "us") printf("%.2f", $1 / 1000); else if ($1 != "") printf("%.2f", $1) }' || true)
    if [[ -n "${FPS}" ]]; then
        TOTAL=$(awk -v a="${TOTAL}" -v b="${FPS}" 'BEGIN { printf("%.2f", a + b) }')
    else
        FPS="NA"
        echo "[WARNING] GPU.${i} produced no throughput; see ${RUN_DIR}/gpu${i}.log"
    fi
    echo "[ Info ] GPU.${i}: ${FPS} fps | median latency: ${LAT:-NA} ms"
    echo "GPU.${i},${FPS},${LAT:-NA}" >> "${RUN_DIR}/summary.csv"
done
DENSITY=$(awk -v t="${TOTAL}" -v f="${TARGET_FPS}" 'BEGIN { printf("%d", int(t / f)) }')
echo "[ Info ] Total inference throughput (${NUM_GPUS} GPUs): ${TOTAL} fps"
echo "[ Info ] Estimated AI stream density (@${TARGET_FPS}fps): ${DENSITY}"
echo "TOTAL,${TOTAL}," >> "${RUN_DIR}/summary.csv"
echo "[ Info ] Results: ${RUN_DIR}"
(( FAILED == 0 )) || { echo "[WARNING] ${FAILED} GPU run(s) failed"; exit 1; }
