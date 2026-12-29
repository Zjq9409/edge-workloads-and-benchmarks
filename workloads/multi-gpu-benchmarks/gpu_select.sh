# SPDX-FileCopyrightText: (C) 2026 Intel Corporation
# SPDX-License-Identifier: Apache-2.0

# Sourced helper. select_gpus <count> <list> sets AVAILABLE_GPUS and GPU_LIST.
# GPU index N is the Nth render node in /dev/dri (GPU.N). <list> is a comma
# separated list of indexes (-L); <count> (-G) selects the first N GPUs.
select_gpus() {
    local count="$1" list="$2" i
    local -a ids=()
    AVAILABLE_GPUS=$(ls /dev/dri/renderD* 2>/dev/null | wc -l)
    (( AVAILABLE_GPUS > 0 )) || { echo "[ERROR] No GPU render nodes found"; return 1; }
    GPU_LIST=()
    if [[ -n "${count}" && -n "${list}" ]]; then
        echo "[ERROR] Use either -G <count> or -L <list>, not both"
        return 1
    fi
    if [[ -n "${list}" ]]; then
        IFS=',' read -ra ids <<< "${list}"
        for i in "${ids[@]}"; do
            if ! [[ "${i}" =~ ^[0-9]+$ ]] || (( i >= AVAILABLE_GPUS )); then
                echo "[ERROR] -L: invalid GPU index '${i}'; valid indexes: 0-$((AVAILABLE_GPUS - 1))"
                return 1
            fi
            GPU_LIST+=("${i}")
        done
    else
        count="${count:-${AVAILABLE_GPUS}}"
        if ! [[ "${count}" =~ ^[1-9][0-9]*$ ]] || (( count > AVAILABLE_GPUS )); then
            echo "[ERROR] -G must be 1-${AVAILABLE_GPUS}"
            return 1
        fi
        for ((i = 0; i < count; i++)); do GPU_LIST+=("${i}"); done
    fi
}
