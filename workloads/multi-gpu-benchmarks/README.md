# Multi-GPU Media + AI Benchmarks

Benchmarks for systems with multiple Intel Arc Pro GPUs. Suggested reading order:

1. [Multi-Arc driver installation guide](../../setup/drivers/MULTI_ARC.md)
2. [Container launcher: one container per GPU](#one-container-per-gpu) (`start_gpu_containers.sh`)
3. [Multi-GPU media decode, max streams](#multi-gpu-decode-benchmark) (`run_multi_gpu_decode.sh`)
4. [Multi-GPU AI inference](#multi-gpu-ai-inference-benchmark) (`run_multi_gpu_vision.sh`)
5. [Multi-GPU media + AI end-to-end, max streams](#multi-gpu-pipeline-benchmark) (`run_multi_gpu_pipeline.sh`)

All multi-GPU scripts detect the number of GPUs from `/dev/dri` and accept `-G <num_gpus>` to use fewer.

---

# AI Pipeline Benchmark

Full AI inference pipeline benchmark with video decode, object detection, tracking, and metadata processing using Intel® DL Streamer.

## Overview

This benchmark measures end-to-end AI pipeline performance including:
- Video decode (H.265)
- Object detection (YOLO models)
- Object tracking
- Metadata processing
- Optional MQTT publishing

Supports multi-process execution for high-density testing and automatic tuning to find optimal stream counts.

## Quick Start

```bash
# AI pipeline with FP32 model (32 streams, 4 processes)
./run_pipeline_benchmark.sh -n 32 -P 4 -d GPU.0 -b 4 -a 

# AI pipeline with INT8 model (higher performance)
./run_pipeline_benchmark.sh -n 48 -P 6 -d GPU.0 -b 4 -a -int8 

# Auto-tune mode (find maximum streams)
./run_pipeline_benchmark.sh -n 40 -d GPU.0 -b 4 -a -T
```

## Usage

```bash
./run_pipeline_benchmark.sh [OPTIONS]
```

### Common Options

For quick reference, these are the most frequently used options:

```
-n <num_streams>   Number of AI streams (default: 1)
-P <num_processes> Number of processes (default: 1)
-d <device>        GPU device: GPU.0, GPU.1 (default: GPU.0)
-b <batch_size>    Inference batch size (default: 1)
-i <duration>      Test duration in seconds (default: 120)
-a                 Enable AI inference (required for AI pipeline)
-M                 Enable GPU monitoring and plots (requires sudo; default: off)
-int8              Use INT8 model (default: FP32 model, executed as FP16 on GPU)
-T                 Enable auto-tune mode
-h                 Show this help message
```

## Examples

### AI Pipeline - FP32 Model

Full pipeline with FP32 YOLO model (32 streams, batch size 4):

```bash
./run_pipeline_benchmark.sh -n 32 -P 4 -d GPU.0 -b 4 -a -i 120
```

### AI Pipeline - INT8 Model (High Performance)

INT8 quantized model for better throughput (48 streams):

```bash
./run_pipeline_benchmark.sh -n 48 -P 6 -d GPU.0 -b 4 -a -int8 -i 120
```

### Auto-Tune Mode

Automatically find maximum stream count:

```bash
# FP32 model
./run_pipeline_benchmark.sh -n 40 -d GPU.0 -b 4 -a -T

# INT8 model
./run_pipeline_benchmark.sh -n 50 -d GPU.0 -b 4 -a -int8 -T

# Custom FPS threshold
./run_pipeline_benchmark.sh -n 40 -d GPU.0 -b 4 -a -T -s 30
```

**Auto-Tune Process:**
1. Tests with initial stream count (short 20s test)
2. Increases streams by 10 until FPS drops below threshold
3. Fine-tunes with step size 2 when approaching limit
4. Reports maximum sustainable stream count


## Output

Results are saved to: `./benchmark_results_<streams>streams_<processes>proc_bs<batch>_<timestamp>/`

### Generated Files

- **summary.txt**: Complete performance summary with system info
- **benchmark.log**: Combined pipeline logs from all processes
- **process_*.log**: Individual process logs
- **gpu_monitor.csv**: GPU metrics from xpu-smi (only with `-M`)
- **gpu_metrics_main.png**: Main GPU metrics visualization (8 charts)
- **gpu_metrics_engines.png**: Engine usage visualization (10 charts)

### Summary Metrics

- **Average Total Throughput**: Aggregate FPS from all streams
- **Throughput per Stream**: Average FPS per stream (should stay ≥ target FPS)
- **Theoretical Stream Density**: Maximum streams at target FPS
- **GPU Metrics**: Average utilization, power, frequency, memory
- **System Information**: CPU, OS, kernel, GPU driver, DLStreamer, OpenVINO versions

## Pipeline Architecture

### Full AI Pipeline (with `-a` flag)

```
Video Decode → Detection → Tracking → Metadata → MQTT → FPS Counter
```

Detailed GStreamer pipeline:

```
multifilesrc → h265parse → vah265dec → vapostproc → 
gvadetect (YOLO) → gvatrack → gvametaconvert → 
gvapython → gvametapublish → gvafpscounter → fakesink
```

**Components:**
- **multifilesrc**: Loops video file
- **vah265dec**: Hardware H.265 decode
- **vapostproc**: GPU post-processing
- **gvadetect**: Object detection with YOLO model
  - Batch processing for efficiency
  - VA-API surface sharing (zero-copy)
- **gvatrack**: Zero-term imageless tracking
- **gvametaconvert**: JSON metadata generation
- **gvapython**: Custom metadata processing (optional)
- **gvametapublish**: MQTT publishing (optional)
- **gvafpscounter**: FPS measurement (starts after 100 frames)



## Custom Metadata Processing

With `-a`, detection results pass through a `gvapython` module before they are published over MQTT. The default, `metadata_postprocess.py`, adds a processing timestamp and object count to each frame. To use your own logic, implement `process_frame(frame)` in a Python file and pass it with `-p <path>`; a path under `/home/dlstreamer/work/` is used directly from the mounted repository.

## Model Selection

### FP32 Model (Default)
- Note: the model file is FP32, but the GPU plugin executes it at FP16 precision by default
- Path: `/home/dlstreamer/work/tools/model-conversion/models/yolo11n/yolo11n_fp32.xml` (kept by `tools/model-conversion/convert_models.sh`)
- Better accuracy
- Lower throughput
- Use for: accuracy-critical applications

### INT8 Model (`-int8` flag)
- Path: `/home/dlstreamer/work/collateral/models/detection/yolov11n_640x640/INT8/yolo11n.xml` (placed by `tools/model-conversion/convert_models.sh`)
- Quantized for performance
- 1.5-2x higher throughput
- Use for: high-density deployments

### Custom Model (`-m` flag)
Override with your own OpenVINO model:

```bash
./run_pipeline_benchmark.sh -n 32 -P 4 -d GPU.0 -b 4 -a \
  -m /path/to/custom_model.xml
```

## Batch Size Optimization

Batch size controls inference efficiency:

| Batch Size | Use Case | Typical Streams |
|------------|----------|-----------------|
| 1 | Low latency, real-time | 8-16 |
| 8-16 | Balanced | 16-32 |
| 32-64 | High throughput | 32-64 |
| 128+ | Maximum density | 64+ |

**Recommendations:**
- Start with batch size = streams / processes
- Monitor GPU utilization (target 90-100%)

> [!NOTE]
> **Intel Arc Pro B-series (B50, B60, B70)**: use batch size **4 or 8** with container `intel/dlstreamer:weekly-2026.3-20261127-ubuntu24`.

> [!TIP]
> **Intel Arc A770**: use batch size **16 or 32** with container `intel/dlstreamer:2026.3.0-ubuntu22`.

## Multi-Process Execution

When using multiple processes (`-P` flag):

- Streams are evenly distributed across processes
- Each process runs independent gst-launch-1.0 instance
- Results aggregated from all processes
- Better GPU utilization at high stream counts

**Example:** 48 streams with 6 processes
- Process 1-6: 8 streams each
- Each process: independent inference instance
- Total throughput: sum of all processes

**Guidelines:**
- Use 1 process for ≤8 streams
- Use 4-6 processes for 32-48 streams
- About 8 streams per process is optimal

## GPU Monitoring

GPU monitoring is off by default. Add `-M` to enable it (requires sudo):

### Metrics Collected (xpu-smi)
- GPU Utilization (%)
- GPU Power (W)
- GPU Frequency (MHz)
- GPU Temperature (°C)
- Memory Usage (MiB)
- Engine Utilization:
  - Compute Engine
  - Decoder Engines (0, 1)
  - Encoder Engines (0, 1)
  - Copy Engine
  - Media Enhancement Engines (0, 1)
- Media Engine Frequency (MHz)

### Visualization
Plots are automatically generated when benchmark completes:
- **gpu_metrics_main.png**: 8 primary metrics
- **gpu_metrics_engines.png**: 10 engine-specific metrics


## Container Images

Recommended images per GPU family (latest images: [Docker Hub](https://hub.docker.com/r/intel/dlstreamer)):

| GPU | Image |
|-----|-------|
| Intel Arc Pro B-series (B50, B60, B70) | `intel/dlstreamer:weekly-2026.3-20261127-ubuntu24` |
| Intel Arc A770 | `intel/dlstreamer:2026.3.0-ubuntu22` |

```bash
docker pull intel/dlstreamer:weekly-2026.3-20261127-ubuntu24   # B-series
docker pull intel/dlstreamer:2026.3.0-ubuntu22                 # A770
export IMAGE=intel/dlstreamer:weekly-2026.3-20261127-ubuntu24  # used by all scripts here
```

`run_pipeline_benchmark.sh`, `start_gpu_containers.sh` and the multi-GPU wrappers use the `IMAGE` environment variable when it is set; `start_gpu_containers.sh -i <image>` overrides it.

## One Container per GPU

`start_gpu_containers.sh` starts one container per GPU. Each GPU is remapped to `card0`/`renderD128` inside its container, so every container sees a single GPU and the benchmark commands run unchanged with `-d GPU.0`.

```bash
./start_gpu_containers.sh              # all GPUs: edge-workloads-benchmarks-GPU0, GPU1, ...
./start_gpu_containers.sh -n 2         # first two GPUs only
docker exec -it edge-workloads-benchmarks-GPU1 bash
./start_gpu_containers.sh -r           # remove the containers
```

The equivalent manual command for the second GPU:

```bash
docker run -idt --name edge-workloads-benchmarks-GPU1 \
    --device=/dev/dri/card2:/dev/dri/card0 \
    --device=/dev/dri/renderD129:/dev/dri/renderD128 \
    --net=host -u root \
    -v "$(pwd)":/home/dlstreamer/work \
    intel/dlstreamer:2026.2.0-ubuntu24 /bin/bash
```

The card number for each render node can differ per system; check `ls /sys/class/drm/renderD129/device/drm/`.

## Multi-GPU Decode Benchmark

`run_multi_gpu_decode.sh` detects the GPUs in the system, creates one container per GPU (see above), runs the decode pipeline on all GPUs concurrently, then reports per-GPU and total throughput. The number of GPUs is not fixed; it follows the render nodes found in `/dev/dri`.

```bash
./run_multi_gpu_decode.sh -m bears_1080.h265 -n 8 -i 120
```

Options: `-G` number of GPUs to use (default: all detected), `-f` per-stream target fps for the max-stream estimate (default: 30), `-m` media file under `collateral/media/<codec>/`, `-n` streams per GPU, `-i` duration in seconds, `-k` keep the containers afterwards. Logs and `summary.csv` are written to `collateral/results/multi-gpu-benchmarks/`.

## Multi-GPU AI Inference Benchmark

`run_multi_gpu_vision.sh` runs `../vision-benchmarks/benchmark_vision.sh` on every GPU concurrently and reports per-GPU and total inference throughput plus an estimated AI stream density (`-f` target fps, default 30). `-G` limits the number of GPUs; other options are passed through and `-d` is set per GPU. Set up the vision benchmark first (`make setup` and `make collateral` in `workloads/vision-benchmarks`).

```bash
./run_multi_gpu_vision.sh -G 2 -m detection/yolov11n_640x640/INT8/yolo11n.xml -i 60 -b 4
```

## Multi-GPU Pipeline Benchmark

`run_multi_gpu_pipeline.sh` runs `run_pipeline_benchmark.sh` on every detected GPU concurrently (`-d GPU.0`, `-d GPU.1`, ...) and reports per-GPU and total throughput. Use `-G <num_gpus>` to limit the number of GPUs (default: all detected). All other options are passed through; do not pass `-d` or `-g`.

```bash
./run_multi_gpu_pipeline.sh -G 2 -n 32 -P 4 -b 4 -a -int8 -i 120
```

Use `-i 60` or longer: about 6 s of pipeline start-up is not counted, and runs shorter than 90% of `-i` are rejected as "terminated early". The default video is `collateral/media/hevc/bears_1080.h265` (created by `make collateral`).

Results are written to `multi_gpu_results_<timestamp>/` (`gpuN/`, `gpuN.log`, `summary.csv`). To install a newer NEO driver build inside the benchmark containers, set `NEO_DRIVER_DIR` to a directory of `.deb` files.

## Decode Benchmark on a Specific GPU

Use `-d GPU.N` of the media benchmark to run pure decode on one GPU; `GPU.N` is the Nth render node in `/dev/dri`. Run it once per GPU and add up the total throughput.

```bash
cd ../media-benchmarks
./benchmark_media.sh -m bears_1080.h265 -n 8 -i 120 -d GPU.0
./benchmark_media.sh -m bears_1080.h265 -n 8 -i 120 -d GPU.1
```

The `Device` column in the result CSV identifies the GPU.

## Related Scripts

- `../media-benchmarks/benchmark_media.sh`: Decode benchmark (`-d GPU.N`)
- `gpu_monitor.sh`: GPU monitoring utility
- `../../tools/model-conversion/`: Model conversion tools
