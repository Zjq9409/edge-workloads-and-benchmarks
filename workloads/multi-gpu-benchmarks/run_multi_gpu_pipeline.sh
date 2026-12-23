#!/bin/bash
# SPDX-FileCopyrightText: (C) 2026 Intel Corporation
# SPDX-License-Identifier: Apache-2.0

# Run run_pipeline_benchmark.sh on every detected GPU concurrently and report
# per-GPU and total throughput. -G <num_gpus> limits how many GPUs are used
# (default: all). Other arguments are passed through to run_pipeline_benchmark.sh,
# except -d/-g which are set per GPU.
#
# Example: ./run_multi_gpu_pipeline.sh -G 2 -n 32 -P 4 -b 16 -a -int8 -i 120

set -uo pipefail

BASEDIR="$(cd "$(dirname "$0")" && pwd)"
START_DELAY=5   # Stagger starts so the shared MQTT broker is created once

AVAILABLE_GPUS=$(ls /dev/dri/renderD* 2>/dev/null | wc -l)
(( AVAILABLE_GPUS > 0 )) || { echo "[ERROR] No GPU render nodes found"; exit 1; }
NUM_GPUS="${AVAILABLE_GPUS}"

ARGS=()
while (( $# > 0 )); do
    case "$1" in
        -G) NUM_GPUS="${2:-}"; shift 2 ;;
        -d|-g) echo "[ERROR] $1 is set per GPU by this script; remove it"; exit 1 ;;
        *) ARGS+=("$1"); shift ;;
    esac
done
if ! [[ "${NUM_GPUS}" =~ ^[1-9][0-9]*$ ]] || (( NUM_GPUS > AVAILABLE_GPUS )); then
    echo "[ERROR] -G must be 1-${AVAILABLE_GPUS}"
    exit 1
fi

RUN_DIR="${BASEDIR}/multi_gpu_results_$(date +%Y%m%d_%H%M%S)"
mkdir -p "${RUN_DIR}"
echo "[ Info ] GPUs: ${NUM_GPUS} of ${AVAILABLE_GPUS} detected"
echo "[ Info ] Results: ${RUN_DIR}"

cd "${BASEDIR}" || exit 1
PIDS=()
for ((i = 0; i < NUM_GPUS; i++)); do
    SKIP_CONTAINER_CLEANUP=1 RESULTS_DIR_OVERRIDE="${RUN_DIR}/gpu${i}" \
        ./run_pipeline_benchmark.sh "${ARGS[@]}" -d "GPU.${i}" > "${RUN_DIR}/gpu${i}.log" 2>&1 &
    PIDS+=($!)
    echo "[ Info ] Started GPU.${i} (pid ${PIDS[-1]})"
    (( i < NUM_GPUS - 1 )) && sleep "${START_DELAY}"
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
    FPS=$(sed -n 's/^Average Total Throughput: \([0-9.]*\) fps.*/\1/p' "${RUN_DIR}/gpu${i}/summary.txt" 2>/dev/null | tail -n1)
    if [[ -n "${FPS}" ]]; then
        TOTAL=$(awk -v a="${TOTAL}" -v b="${FPS}" 'BEGIN { printf("%.2f", a + b) }')
    else
        FPS="NA"
        echo "[WARNING] GPU.${i} produced no summary; see ${RUN_DIR}/gpu${i}.log"
    fi
    echo "[ Info ] GPU.${i}: ${FPS} fps"
    echo "GPU.${i},${FPS}" >> "${RUN_DIR}/summary.csv"
done
echo "[ Info ] Total throughput (${NUM_GPUS} GPUs): ${TOTAL} fps"
echo "TOTAL,${TOTAL}" >> "${RUN_DIR}/summary.csv"
(( FAILED == 0 )) || { echo "[WARNING] ${FAILED} GPU run(s) failed"; exit 1; }
