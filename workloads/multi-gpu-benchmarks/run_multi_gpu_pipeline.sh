#!/bin/bash
# SPDX-FileCopyrightText: (C) 2026 Intel Corporation
# SPDX-License-Identifier: Apache-2.0

# Run run_pipeline_benchmark.sh on every detected GPU concurrently and report
# per-GPU and total throughput. -G <list> picks GPU indexes
# (e.g. 1 or 0,2); default: all. Other arguments are passed through to run_pipeline_benchmark.sh,
# except -d/-g which are set per GPU. -k keeps the containers (named
# <prefix><N>), -u runs in existing containers <prefix><N>, -c sets the prefix.
#
# Example: ./run_multi_gpu_pipeline.sh -G 0,1 -n 32 -P 4 -b 4 -a -int8 -i 120

set -uo pipefail

BASEDIR="$(cd "$(dirname "$0")" && pwd)"
START_DELAY=5   # Stagger starts so the shared MQTT broker is created once

GPU_LIST_ARG=""
PREFIX="edge-workloads-benchmarks-GPU"
KEEP=false
USE_EXISTING=false

ARGS=()
while (( $# > 0 )); do
    case "$1" in
        -G) GPU_LIST_ARG="${2:-}"; shift 2 ;;
        -u) USE_EXISTING=true; shift ;;
        -k) KEEP=true; shift ;;
        -c) PREFIX="${2:-}"; shift 2 ;;
        -d|-g) echo "[ERROR] $1 is set per GPU by this script; remove it"; exit 1 ;;
        *) ARGS+=("$1"); shift ;;
    esac
done
source "${BASEDIR}/gpu_select.sh"
select_gpus "${GPU_LIST_ARG}" || exit 1
NUM_GPUS=${#GPU_LIST[@]}
GPU_CSV="$(IFS=,; echo "${GPU_LIST[*]}")"
[[ "${USE_EXISTING}" == true ]] && { require_containers "${PREFIX}" || exit 1; }

RUN_DIR="${BASEDIR}/multi_gpu_results_$(date +%Y%m%d_%H%M%S)"
mkdir -p "${RUN_DIR}"
echo "[ Info ] GPUs: ${GPU_CSV} (${NUM_GPUS} of ${AVAILABLE_GPUS} detected)"
echo "[ Info ] Results: ${RUN_DIR}"

cd "${BASEDIR}" || exit 1
PIDS=()
STARTED=0
for i in "${GPU_LIST[@]}"; do
    CONTAINER_ENV=()
    if [[ "${USE_EXISTING}" == true ]]; then
        CONTAINER_ENV=(REUSE_CONTAINER="${PREFIX}${i}")
    elif [[ "${KEEP}" == true ]]; then
        CONTAINER_ENV=(CONTAINER_NAME_OVERRIDE="${PREFIX}${i}" KEEP_CONTAINER=1)
    fi
    env "${CONTAINER_ENV[@]}" SKIP_CONTAINER_CLEANUP=1 RESULTS_DIR_OVERRIDE="${RUN_DIR}/gpu${i}" \
        ./run_pipeline_benchmark.sh "${ARGS[@]}" -d "GPU.${i}" > "${RUN_DIR}/gpu${i}.log" 2>&1 &
    PIDS+=($!)
    echo "[ Info ] Started GPU.${i} (pid ${PIDS[-1]})"
    STARTED=$((STARTED + 1))
    (( STARTED < NUM_GPUS )) && sleep "${START_DELAY}"
done

FAILED=0
for pid in "${PIDS[@]}"; do wait "${pid}" || FAILED=$((FAILED + 1)); done

TOTAL=0
echo "GPU,Throughput (fps)" > "${RUN_DIR}/summary.csv"
echo ""
echo "================="
echo "=    Summary    ="
echo "================="
for i in "${GPU_LIST[@]}"; do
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
