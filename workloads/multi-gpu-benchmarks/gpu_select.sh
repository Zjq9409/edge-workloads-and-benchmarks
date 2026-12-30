# SPDX-FileCopyrightText: (C) 2026 Intel Corporation
# SPDX-License-Identifier: Apache-2.0

# Sourced helper. select_gpus <list> sets AVAILABLE_GPUS and GPU_LIST;
# require_containers <prefix> checks that <prefix><N> is running for every selected GPU.
# GPU index N is the Nth render node in /dev/dri (GPU.N). <list> is a comma
# separated list of indexes (-G); empty means all GPUs.
select_gpus() {
    local list="$1" i
    local -a ids=()
    AVAILABLE_GPUS=$(ls /dev/dri/renderD* 2>/dev/null | wc -l)
    (( AVAILABLE_GPUS > 0 )) || { echo "[ERROR] No GPU render nodes found"; return 1; }
    GPU_LIST=()
    if [[ -n "${list}" ]]; then
        IFS=',' read -ra ids <<< "${list}"
        for i in "${ids[@]}"; do
            if ! [[ "${i}" =~ ^[0-9]+$ ]] || (( i >= AVAILABLE_GPUS )); then
                echo "[ERROR] -G: invalid GPU index '${i}'; valid indexes: 0-$((AVAILABLE_GPUS - 1))"
                return 1
            fi
            GPU_LIST+=("${i}")
        done
    else
        for ((i = 0; i < AVAILABLE_GPUS; i++)); do GPU_LIST+=("${i}"); done
    fi
}

require_containers() {
    local prefix="$1" i
    local -a missing=()
    for i in "${GPU_LIST[@]}"; do
        [[ "$(docker inspect -f '{{.State.Running}}' "${prefix}${i}" 2>/dev/null)" == "true" ]] || missing+=("${prefix}${i}")
    done
    if (( ${#missing[@]} > 0 )); then
        echo "[ERROR] -u: container(s) not running: ${missing[*]}"
        return 1
    fi
}
