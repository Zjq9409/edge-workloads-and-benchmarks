# Multi-Arc GPU Setup

Platform and driver setup for systems with 2, 4, or 8 Intel Arc Pro GPUs (B50, B60, B60 Dual, B70).
After setup, continue with the [multi-GPU benchmarks](../../workloads/multi-gpu-benchmarks/README.md).

## Validated Configuration

| Item | Version |
|------|---------|
| OS | Ubuntu 24.04.4 LTS |
| Kernel | 6.17.0-1009-intel |
| Driver | multi-arc-bmg-offline-installer-26.39.10.2 |
| Container image | intel/dlstreamer:weekly-2026.3-20261127-ubuntu24 |

## Hardware

Use a Xeon platform with 2, 4, or 8 Arc Pro GPUs. Provide external power per GPU model; the Arc Pro B50 needs no external power connector.

### BIOS Settings

- Enable **Re-Size BAR Support**.
- **Arc Pro B60 Dual 48GB only**: set PCIe bifurcation under `Socket Configuration -> IIO Configuration -> Socket1 Configuration`. Mandatory on two-socket systems.
- Disable **Intel VT for Directed I/O (VT-d)** under `Socket Configuration -> IIO Configuration`. This option affects P2P communication.
- **Arc Pro B70 only**: enable **Above 4G Decoding** under `Advanced -> PCI Subsystem Settings`.

## Software Installation

### 1. Install the OS

Install Ubuntu 24.04.4 ([desktop](https://releases.ubuntu.com/noble/ubuntu-24.04.4-desktop-amd64.iso) or [server](https://releases.ubuntu.com/noble/ubuntu-24.04.4-live-server-amd64.iso)). With the desktop OS, the HDMI port of the first GPU can be used.

### 2. Verify the GPUs on PCIe

```bash
lspci | grep e223    # Arc Pro B70 device ID; one line per GPU
```

### 3. Install the Driver

Requires network access to APT and a sudo-capable account.

```bash
wget -c "https://cdrdv2.intel.com/v1/dl/getContent/929595/929588?filename=multi-arc-bmg-offline-installer-26.39.10.2-combo.tar.xz" \
    -O multi-arc-bmg-offline-installer-26.39.10.2-combo.tar.xz
xz -d multi-arc-bmg-offline-installer-26.39.10.2-combo.tar.xz
tar -xvf multi-arc-bmg-offline-installer-26.39.10.2-combo.tar
cd multi-arc-bmg-offline-installer-26.39.10.2-combo

# Upgrade installs only
sudo apt --fix-broken install
sudo apt autoremove

sudo ./installer.sh
sudo reboot
```

### 4. Pin the Kernel and Configure Access

```bash
uname -r    # Expect 6.17.0-1009-intel
sudo apt-mark hold linux-image-generic linux-headers-generic

# Set APT::Periodic::Update-Package-Lists from "1" to "0"
sudo vim /etc/apt/apt.conf.d/10periodic

sudo gpasswd -a "${USER}" render
sudo reboot
```

### 5. Verify

```bash
xpu-smi discovery                  # Lists every GPU
source /opt/intel/oneapi/setvars.sh
sycl-ls                            # Shows the driver version and GPU devices
ls /dev/dri                        # One card and one renderD node per GPU
```

### 6. Lock CPU and GPU Frequencies

Before benchmarking, run the performance script shipped with the installer:

```bash
cd multi-arc-bmg-offline-installer-26.39.10.2-combo
sudo bash ./scripts/evaluation/setup_perf.sh
```

## Docker Containers for Multi-GPU Runs

[start_gpu_containers.sh](../../workloads/multi-gpu-benchmarks/start_gpu_containers.sh) starts one container per GPU, detecting the GPUs in the system. Inside every container the GPU appears as `card0`/`renderD128`, so each container sees a single GPU. The repository root is mounted at `/home/dlstreamer/work`, which includes `collateral/models`.

```bash
cd workloads/multi-gpu-benchmarks
./start_gpu_containers.sh          # all GPUs: edge-workloads-benchmarks-GPU0, GPU1, ...
./start_gpu_containers.sh -n 2     # first two GPUs only
docker exec -it edge-workloads-benchmarks-GPU1 bash
./start_gpu_containers.sh -r       # remove the containers
```

Options: `-n` number of GPUs, `-i` image, `-m` mount directory, `-p` container name prefix, `-r` remove.
