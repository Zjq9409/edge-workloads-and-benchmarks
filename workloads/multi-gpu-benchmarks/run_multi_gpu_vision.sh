#!/bin/bash
# SPDX-FileCopyrightText: (C) 2026 Intel Corporation
# SPDX-License-Identifier: Apache-2.0

# Run ../vision-benchmarks/benchmark_vision.sh on every GPU concurrently and
# report per-GPU and total inference throughput. -G limits the GPU count and
# -f sets the per-stream target fps for the stream density estimate. Other
# arguments are passed through; -d is set per GPU.
#
# Example: ./run_multi_gpu_vision.sh -G 2 -m detection/yolov11n_640x640/INT8/yolo11n.xml -i 60 -b 4

set -uo pipefail

BASEDIR="$(cd "$(dirname "$0")" && pwd)"
VISION_DIR="$(cd "${BASEDIR}/../vision-benchmarks" && pwd)"
TARGET_FPS=25

AVAILABLE_GPUS=$(ls /dev/dri/renderD* 2>/dev/null | wc -l)
(( AVAILABLE_GPUS > 0 )) || { echo "[ERROR] No GPU render nodes found"; exit 1; }
NUM_GPUS="${AVAILABLE_GPUS}"

ARGS=()
while (( $# > 0 )); do
    case "$1" in
        -G) NUM_GPUS="${2:-}"; shift 2 ;;
        -f) TARGET_FPS="${2:-}"; shift 2 ;;
        -d) echo "[ERROR] -d is set per GPU by this script; remove it"; exit 1 ;;
        *) ARGS+=("$1"); shift ;;
    esac
done
if ! [[ "${NUM_GPUS}" =~ ^[1-9][0-9]*$ ]] || (( NUM_GPUS > AVAILABLE_GPUS )); then
    echo "[ERROR] -G must be 1-${AVAILABLE_GPUS}"
    exit 1
fi
[[ "${TARGET_FPS}" =~ ^[1-9][0-9]*$ ]] || { echo "[ERROR] -f must be a positive integer"; exit 1; }

RUN_DIR="${BASEDIR}/multi_gpu_vision_results_$(date +%Y%m%d_%H%M%S)"
mkdir -p "${RUN_DIR}"
echo "[ Info ] GPUs: ${NUM_GPUS} of ${AVAILABLE_GPUS} detected"
echo "[ Info ] Results: ${RUN_DIR}"

cd "${VISION_DIR}" || exit 1
PIDS=()
for ((i = 0; i < NUM_GPUS; i++)); do
    ./benchmark_vision.sh "${ARGS[@]}" -d "GPU.${i}" > "${RUN_DIR}/gpu${i}.log" 2>&1 &
    PIDS+=($!)
    echo "[ Info ] Started GPU.${i} (pid ${PIDS[-1]})"
done

FAILED=0
for pid in "${PIDS[@]}"; do wait "${pid}" || FAILED=$((FAILED + 1)); done

TOTAL=0
echo "GPU,Throughput (fps)" > "${RUN_DIR}/summary.csv"
echo ""
echo "================="
echo "=    Summary    ="
echo "================="
for ((i = 0; i < NUM_GPUS; i++)); do
    FPS=$(grep -oP 'Throughput:\s+\K[\d.]+' "${RUN_DIR}/gpu${i}.log" | tail -n1)
    if [[ -n "${FPS}" ]]; then
        TOTAL=$(awk -v a="${TOTAL}" -v b="${FPS}" 'BEGIN { printf("%.2f", a + b) }')
    else
        FPS="NA"
        echo "[WARNING] GPU.${i} produced no throughput; see ${RUN_DIR}/gpu${i}.log"
    fi
    echo "[ Info ] GPU.${i}: ${FPS} fps"
    echo "GPU.${i},${FPS}" >> "${RUN_DIR}/summary.csv"
done
DENSITY=$(awk -v t="${TOTAL}" -v f="${TARGET_FPS}" 'BEGIN { printf("%d", int(t / f)) }')
echo "[ Info ] Total inference throughput (${NUM_GPUS} GPUs): ${TOTAL} fps"
echo "[ Info ] Estimated AI stream density (@${TARGET_FPS}fps): ${DENSITY}"
echo "TOTAL,${TOTAL}" >> "${RUN_DIR}/summary.csv"
(( FAILED == 0 )) || { echo "[WARNING] ${FAILED} GPU run(s) failed"; exit 1; }
