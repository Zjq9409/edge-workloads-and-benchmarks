# Multi-GPU Media + AI Benchmarks

Benchmarks for systems with multiple Intel Arc Pro GPUs. Suggested reading order:

1. [Multi-Arc driver installation guide](../../setup/drivers/MULTI_ARC.md)
2. [Container launcher: one container per GPU](#one-container-per-gpu) (`start_gpu_containers.sh`)
3. [Multi-GPU media decode, max streams](#multi-gpu-decode-benchmark) (`run_multi_gpu_decode.sh`)
4. [Multi-GPU AI inference](#multi-gpu-ai-inference-benchmark) (`run_multi_gpu_vision.sh`)
5. [Multi-GPU media + AI end-to-end, max streams](#multi-gpu-pipeline-benchmark) (`run_multi_gpu_pipeline.sh`)

All multi-GPU scripts detect the number of GPUs from `/dev/dri` and accept `-G <num_gpus>` to use fewer. The commands to run them in order are in [Run Steps](#run-steps).

## Run Steps

1. **Install the driver** following [MULTI_ARC.md](../../setup/drivers/MULTI_ARC.md); `xpu-smi discovery` must list all GPUs.
2. **Prepare the machine** (once):
   ```bash
   git clone https://github.com/Zjq9409/edge-workloads-and-benchmarks.git && cd edge-workloads-and-benchmarks
   git checkout demo/multi-gpu
   ./setup/install_prerequisites.sh
   make collateral                      # models and 1080p/4K media
   ```
3. **Create the 720p 25 fps test video** (see [720p 25 fps Test Video](#720p-25-fps-test-video)):
   ```bash
   cd workloads/multi-gpu-benchmarks
   ./make_720p_media.sh
   ```
4. **Containers** (optional): `./start_gpu_containers.sh`. The decode and pipeline scripts create and remove their own containers.
5. **Decode, max streams**:
   ```bash
   ./run_multi_gpu_decode.sh -m bears_720p25.h265 -f 25 -n 8 -i 120
   ```
6. **AI inference** (run `make setup` in `workloads/vision-benchmarks` first):
   ```bash
   ./run_multi_gpu_vision.sh -m detection/yolov11n_640x640/INT8/yolo11n.xml -b 4 -f 25 -i 60
   ```
7. **End-to-end media + AI**:
   ```bash
   ./run_multi_gpu_pipeline.sh -n 32 -P 4 -b 4 -a -int8 -i 120 -t 25 \
       -v /home/dlstreamer/work/collateral/media/hevc/bears_720p25.h265
   ```

Common options: `-G <num_gpus>` use fewer GPUs, `-T` auto-tune the maximum streams (pipeline), `-M` enable GPU monitoring (requires sudo), `IMAGE=<image>` override the container image.

Results: decode in `collateral/results/multi-gpu-benchmarks/decode_<time>/`, AI inference in `multi_gpu_vision_results_<time>/`, end-to-end in `multi_gpu_results_<time>/` (each has `summary.csv`).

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

## 720p 25 fps Test Video

The default video is the 1080p `collateral/media/hevc/bears_1080.h265` from `make collateral`. `make_720p_media.sh` creates a 720p, 25 fps H.265 version from the 4K source (GPU transcode in the DL Streamer container) and repeats it 100 times so long runs do not hit end-of-stream:

```bash
./make_720p_media.sh                       # tools/media-downloader/media/mp4/bears.mp4 -> collateral/media/hevc/bears_720p25.h265
./make_720p_media.sh -s <apple.mp4> -b 1500 -f 25 -l 100
```

Use it with the multi-GPU scripts:

```bash
./run_multi_gpu_decode.sh -m bears_720p25.h265 -f 25 -n 8 -i 120
./run_multi_gpu_pipeline.sh -n 32 -P 4 -b 4 -a -i 120 -t 25 -v /home/dlstreamer/work/collateral/media/hevc/bears_720p25.h265
```

`media-benchmarks/benchmark_media.sh` only accepts file names containing `_1080` or `_4k`, so it cannot use this file.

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
> **Intel Arc Pro B-series (B50, B60, B70)**: use batch size **4 or 8** (container: see [One Container per GPU](#one-container-per-gpu)).

> [!TIP]
> **Intel Arc A770**: use batch size **16 or 32** (container: see [One Container per GPU](#one-container-per-gpu)).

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


## One Container per GPU

`start_gpu_containers.sh` starts one container per GPU, detecting the number of GPUs in the system. Each GPU is remapped to `card0`/`renderD128` inside its container, so every container sees a single GPU and the benchmark commands run unchanged with `-d GPU.0`.

The image is chosen automatically for each GPU (latest images: [Docker Hub](https://hub.docker.com/r/intel/dlstreamer)):

| GPU | Image |
|-----|-------|
| Intel Arc Pro B-series (B50, B60, B70) | `intel/dlstreamer:weekly-2026.3-20261127-ubuntu24` |
| Intel Arc A770 | `intel/dlstreamer:2026.3.0-ubuntu22` |

```bash
./start_gpu_containers.sh              # all GPUs: edge-workloads-benchmarks-GPU0, GPU1, ...
./start_gpu_containers.sh -n 2         # first two GPUs only
docker exec -it edge-workloads-benchmarks-GPU1 bash
./start_gpu_containers.sh -r           # remove the containers
```

To use a different image for all containers, pass `-i <image>` or set `IMAGE`; `run_pipeline_benchmark.sh` and the multi-GPU wrappers also honor `IMAGE`. Pull images in advance, for example `docker pull intel/dlstreamer:2026.3.0-ubuntu22`.

The equivalent manual command for the second GPU:

```bash
docker run -idt --name edge-workloads-benchmarks-GPU1 \
    --device=/dev/dri/card2:/dev/dri/card0 \
    --device=/dev/dri/renderD129:/dev/dri/renderD128 \
    --net=host -u root \
    -v "$(pwd)":/home/dlstreamer/work \
    intel/dlstreamer:weekly-2026.3-20261127-ubuntu24 /bin/bash
```

The card number for each render node can differ per system; check `ls /sys/class/drm/renderD129/device/drm/`.

## Multi-GPU Decode Benchmark

`run_multi_gpu_decode.sh` detects the GPUs in the system, creates one container per GPU (see above), runs the decode pipeline on all GPUs concurrently, then reports per-GPU and total throughput. The number of GPUs is not fixed; it follows the render nodes found in `/dev/dri`.

```bash
./run_multi_gpu_decode.sh -m bears_1080.h265 -n 8 -i 120
```

Options: `-G` number of GPUs to use (default: all detected), `-f` per-stream target fps for the max-stream estimate (default: 30), `-m` media file under `collateral/media/<codec>/`, `-n` streams per GPU, `-i` duration in seconds, `-k` keep the containers afterwards. Logs and `summary.csv` are written to `collateral/results/multi-gpu-benchmarks/`.

### Decode on a single GPU

To measure one GPU only, use `-d GPU.N` of the media benchmark (`GPU.N` is the Nth render node in `/dev/dri`); the `Device` column in its result CSV identifies the GPU.

```bash
cd ../media-benchmarks
./benchmark_media.sh -m bears_1080.h265 -n 8 -i 120 -d GPU.1
```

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

## Related Scripts

- `../media-benchmarks/benchmark_media.sh`: Decode benchmark (`-d GPU.N`)
- `gpu_monitor.sh`: GPU monitoring utility
- `../../tools/model-conversion/`: Model conversion tools
