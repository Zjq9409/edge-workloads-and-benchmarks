# SPDX-FileCopyrightText: (C) 2026 Intel Corporation
# SPDX-License-Identifier: Apache-2.0

# Sourced helper. select_gpus <list> sets AVAILABLE_GPUS and GPU_LIST.
# GPU index N is the Nth render node in /dev/dri (GPU.N). <list> is a comma
# separated list of indexes (-L); empty means all GPUs.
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
                echo "[ERROR] -L: invalid GPU index '${i}'; valid indexes: 0-$((AVAILABLE_GPUS - 1))"
                return 1
            fi
            GPU_LIST+=("${i}")
        done
    else
        for ((i = 0; i < AVAILABLE_GPUS; i++)); do GPU_LIST+=("${i}"); done
    fi
}
