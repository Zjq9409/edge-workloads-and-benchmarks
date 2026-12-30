# Multi-GPU Media + AI Benchmarks

Benchmarks for systems with multiple Intel Arc GPUs (Arc Pro B-series, Arc A770). All multi-GPU scripts detect the GPUs from `/dev/dri`. `GPU.N` is the Nth render node; by default all GPUs are used and `-G <list>` picks specific ones (for example `-G 1` or `-G 0,2`).

## Run Steps

1. **Install the driver** following [MULTI_ARC.md](../../setup/drivers/MULTI_ARC.md); `xpu-smi discovery` must list all GPUs.
2. **Prepare the machine** (once):
   ```bash
   git clone https://github.com/Zjq9409/edge-workloads-and-benchmarks.git && cd edge-workloads-and-benchmarks
   git checkout demo/multi-gpu
   ./setup/install_prerequisites.sh
   make collateral                      # models and 1080p/4K media
   ```
3. **Create the 720p 25 fps test video**, the default video of all scripts ([details](#720p-25-fps-test-video)):
   ```bash
   cd workloads/multi-gpu-benchmarks
   ./make_720p_media.sh
   ```
4. **Decode, max streams** ([details](#multi-gpu-decode-benchmark)):
   ```bash
   ./run_multi_gpu_decode.sh -n 8 -i 120
   ```
5. **AI inference, max throughput** ([details](#multi-gpu-ai-inference-benchmark)):
   ```bash
   ./run_multi_gpu_vision.sh -m detection/yolov11n_640x640/INT8/yolo11n.xml -b 4 -i 60
   ```
6. **End-to-end media + AI, max streams** ([details](#multi-gpu-pipeline-benchmark)):
   ```bash
   ./run_multi_gpu_pipeline.sh -n 32 -P 4 -b 4 -a -int8 -i 120
   ```

The scripts create and remove their own containers, one per GPU; use `-k` to keep them or `-u` to use your own ([details](#one-container-per-gpu)).

Common options: `-G <list>` use specific GPUs (e.g. `-G 1`; default: all), `-T` auto-tune the maximum streams (pipeline), `-M` enable GPU monitoring (requires sudo), `IMAGE=<image>` override the container image.

## 720p 25 fps Test Video

The default video of all multi-GPU scripts is the 720p, 25 fps `collateral/media/hevc/bears_720p25.h265`. `make_720p_media.sh` creates it from the 4K source (GPU transcode in the DL Streamer container) and repeats it 100 times so long runs do not hit end-of-stream. Create it once before running the benchmarks:

```bash
./make_720p_media.sh                       # tools/media-downloader/media/mp4/bears.mp4 -> collateral/media/hevc/bears_720p25.h265
./make_720p_media.sh -s <apple.mp4> -b 1500 -f 25 -l 100
```

Use another file with `-m <file>` (decode, under `collateral/media/hevc/`) or `-v <container path>` (pipeline), for example the 1080p `bears_1080.h265` from `make collateral`.

## One Container per GPU

`start_gpu_containers.sh` starts one container per GPU, detecting the number of GPUs in the system. Each container only gets the card and render node of its GPU, so it sees a single GPU (`GPU.0` for OpenVINO inside the container).

The image is chosen automatically for each GPU (latest images: [Docker Hub](https://hub.docker.com/r/intel/dlstreamer)):

| GPU | Image |
|-----|-------|
| Intel Arc Pro B-series (B50, B60, B70) | `intel/dlstreamer:weekly-2026.3-20261127-ubuntu24` |
| Intel Arc A770 | `intel/dlstreamer:2026.3.0-ubuntu22` |

```bash
./start_gpu_containers.sh              # all GPUs: edge-workloads-benchmarks-GPU0, GPU1, ...
./start_gpu_containers.sh -G 0,1       # GPU.0 and GPU.1 only
./start_gpu_containers.sh -G 1         # only GPU.1 (container edge-workloads-benchmarks-GPU1)
docker exec -it edge-workloads-benchmarks-GPU1 bash
./start_gpu_containers.sh -r           # remove the containers
```

To use a different image for all containers, pass `-i <image>` or set `IMAGE`; `run_pipeline_benchmark.sh` and the multi-GPU wrappers also honor `IMAGE`. Pull images in advance, for example `docker pull intel/dlstreamer:2026.3.0-ubuntu22`.

The equivalent manual command for the second GPU:

```bash
docker run -idt --name edge-workloads-benchmarks-GPU1 \
    --device=/dev/dri/card2 \
    --device=/dev/dri/renderD129 \
    --net=host -u root \
    -v "$(pwd)":/home/dlstreamer/work \
    intel/dlstreamer:weekly-2026.3-20261127-ubuntu24 /bin/bash
```

The card number for each render node can differ per system; check `ls /sys/class/drm/renderD129/device/drm/`.

Do not rename the device nodes (for example `--device=/dev/dri/renderD129:/dev/dri/renderD128`): VA-API fails for the renamed node on the second and later GPUs, and decoding silently falls back to the CPU.

### Keep or use your own containers

The decode, AI inference and pipeline scripts create and remove their own containers, named `<prefix><N>` (default prefix `edge-workloads-benchmarks-GPU`). Use `-k` to keep them after the run, `-u` to run in containers you created yourself (they are not created, replaced or removed), and `-c <prefix>` to change the name prefix.

```bash
./run_multi_gpu_decode.sh -k -n 8 -i 120            # keep the containers
./run_multi_gpu_decode.sh -u -c mygpu -n 8 -i 120   # use mygpu0, mygpu1, ...
```

A container used with `-u` must be running, be named `<prefix><N>` for GPU N, have the repository mounted at `/home/dlstreamer/work`, and contain only the card and render node of its GPU (same names as on the host, as in the manual command above).

## Multi-GPU Decode Benchmark

`run_multi_gpu_decode.sh` detects the GPUs in the system, creates one container per GPU (see above), runs the decode pipeline on all GPUs concurrently, then reports per-GPU and total throughput. The number of GPUs is not fixed; it follows the render nodes found in `/dev/dri`.

```bash
./run_multi_gpu_decode.sh -n 8 -i 120
```

Options: `-G` pick GPU indexes such as `1` or `0,2` (default: all detected), `-f` per-stream target fps for the max-stream estimate (default: 25), `-m` media file under `collateral/media/<codec>/` (default: `bears_720p25.h265`), `-n` streams per GPU, `-i` duration in seconds, `-k` keep the containers afterwards, `-u` use existing containers and `-c` their name prefix. Logs and `summary.csv` are written to `collateral/results/multi-gpu-benchmarks/`.

For a single GPU use `-G <index>`, for example `-G 1` for the second GPU.

## Multi-GPU AI Inference Benchmark

`run_multi_gpu_vision.sh` creates one container per GPU (see above) and runs the OpenVINO `benchmark_app` in each container concurrently, then reports per-GPU and total inference throughput, the median latency and an estimated AI stream density (`-f` target fps, default 25). The default `-e tput` mode uses `benchmark_app -hint throughput`, so the result is the maximum inference throughput of each GPU at the given batch size; the input is random data and only the model runs (no decode, tracking or classification), so it is higher than the end-to-end result. `-e latency` measures single-request latency and is not a throughput maximum. The model is read from the mounted repository, so it must be inside the repository (default: `collateral/models/detection/yolov11n_640x640/INT8/yolo11n.xml` from `make collateral`).

```bash
./run_multi_gpu_vision.sh -m detection/yolov11n_640x640/INT8/yolo11n.xml -b 4 -i 60
```

Options: `-G` pick GPU indexes such as `1` or `0,2` (default: all detected), `-m` model `.xml` (relative to `collateral/models` or a path inside the repository), `-b` batch size (default: 4), `-e` `tput` or `latency` (default: `tput`), `-i` duration in seconds (default: 60), `-f` target fps for the density estimate, `-k` keep the containers afterwards, `-u` use existing containers, `-c` their name prefix. Recommended batch sizes per GPU family are in [Batch Size](#batch-size). Logs and `summary.csv` are written to `collateral/results/multi-gpu-benchmarks/vision_<time>/`.

## Multi-GPU Pipeline Benchmark

`run_multi_gpu_pipeline.sh` runs `run_pipeline_benchmark.sh` on every detected GPU concurrently (`-d GPU.0`, `-d GPU.1`, ...) and reports per-GPU and total throughput. Use `-G <list>` for specific GPUs (default: all detected), `-k` to keep the containers, `-u` to use existing ones and `-c` for their name prefix. All other options are passed through; do not pass `-d` or `-g`.

```bash
./run_multi_gpu_pipeline.sh -n 32 -P 4 -b 4 -a -int8 -i 120
```

Use `-i 60` or longer: about 6 s of pipeline start-up is not counted, and runs shorter than 90% of `-i` are rejected as "terminated early".

Results are written to `multi_gpu_results_<timestamp>/` (`gpuN/`, `gpuN.log`, `summary.csv`).

### Batch Size

The batch size (`-b`) applies to the AI inference and pipeline benchmarks. Start with batch size = streams / processes and monitor GPU utilization (target 90-100%).

> [!NOTE]
> **Intel Arc Pro B-series (B50, B60, B70)**: use batch size **4 or 8** (container: see [One Container per GPU](#one-container-per-gpu)).

> [!TIP]
> **Intel Arc A770**: use batch size **16 or 32** (container: see [One Container per GPU](#one-container-per-gpu)).

## Scripts

| Script | Purpose |
|--------|---------|
| `start_gpu_containers.sh` | One container per GPU, image chosen per GPU family |
| `make_720p_media.sh` | Create the 720p 25 fps H.265 test video |
| `run_multi_gpu_decode.sh` | Concurrent decode on all GPUs, max streams |
| `run_multi_gpu_vision.sh` | Concurrent OpenVINO `benchmark_app` in one container per GPU |
| `run_multi_gpu_pipeline.sh` | Concurrent end-to-end pipeline on all GPUs |
| `run_pipeline_benchmark.sh` | Single-GPU pipeline benchmark used by the wrapper; reference below |
| `metadata_postprocess.py` | Default `gvapython` module |
| `gpu_select.sh` | Helper that resolves `-G` (sourced by the scripts above) |
| `gpu_monitor.sh`, `plot_gpu_metrics.py` | GPU monitoring and plots (`-M`) |

## Single-GPU Pipeline Reference

`run_pipeline_benchmark.sh` is the single-GPU benchmark behind `run_multi_gpu_pipeline.sh`. Full AI inference pipeline benchmark with video decode, object detection, tracking, and metadata processing using Intel® DL Streamer.

### Overview

This benchmark measures end-to-end AI pipeline performance including:
- Video decode (H.265)
- Object detection (YOLO models)
- Object tracking
- Metadata processing
- Optional MQTT publishing

Supports multi-process execution for high-density testing and automatic tuning to find optimal stream counts.

### Usage

```bash
./run_pipeline_benchmark.sh [OPTIONS]
```

#### Common Options

For quick reference, these are the most frequently used options:

```
-n <num_streams>   Number of AI streams (default: 1)
-P <num_processes> Number of processes (default: 1)
-d <device>        GPU device: GPU.0, GPU.1 (default: GPU.0)
-b <batch_size>    Inference batch size (default: 1)
-i <duration>      Test duration in seconds (default: 120)
-t <fps>           Target frame rate per stream (default: 25)
-v <video>         Video file, path inside the container (default: collateral/media/hevc/bears_720p25.h265)
-a                 Enable AI inference (required for AI pipeline)
-M                 Enable GPU monitoring and plots (requires sudo; default: off)
-int8              Use INT8 model (default: FP32 model, executed as FP16 on GPU)
-T                 Enable auto-tune mode
-h                 Show this help message
```

### Examples

#### AI Pipeline - FP32 Model

Full pipeline with FP32 YOLO model (32 streams, batch size 4):

```bash
./run_pipeline_benchmark.sh -n 32 -P 4 -d GPU.0 -b 4 -a -i 120
```

#### AI Pipeline - INT8 Model (High Performance)

INT8 quantized model for better throughput (48 streams):

```bash
./run_pipeline_benchmark.sh -n 48 -P 6 -d GPU.0 -b 4 -a -int8 -i 120
```

#### Auto-Tune Mode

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

### Output

Results are saved to: `./benchmark_results_<streams>streams_<processes>proc_bs<batch>_<timestamp>/`

#### Generated Files

- **summary.txt**: Complete performance summary with system info
- **benchmark.log**: Combined pipeline logs from all processes
- **process_*.log**: Individual process logs
- **gpu_monitor.csv**: GPU metrics from xpu-smi (only with `-M`)
- **gpu_metrics_main.png**: Main GPU metrics visualization (8 charts)
- **gpu_metrics_engines.png**: Engine usage visualization (10 charts)

#### Summary Metrics

- **Average Total Throughput**: Aggregate FPS from all streams
- **Throughput per Stream**: Average FPS per stream (should stay ≥ target FPS)
- **Theoretical Stream Density**: Maximum streams at target FPS
- **GPU Metrics**: Average utilization, power, frequency, memory
- **System Information**: CPU, OS, kernel, GPU driver, DLStreamer, OpenVINO versions

### Pipeline Architecture

#### Full AI Pipeline (with `-a` flag)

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

### Custom Metadata Processing

With `-a`, detection results pass through a `gvapython` module before they are published over MQTT. The default, `metadata_postprocess.py`, adds a processing timestamp and object count to each frame. To use your own logic, implement `process_frame(frame)` in a Python file and pass it with `-p <path>`; a path under `/home/dlstreamer/work/` is used directly from the mounted repository.

### Model Selection

#### FP32 Model (Default)
- Note: the model file is FP32, but the GPU plugin executes it at FP16 precision by default
- Path: `/home/dlstreamer/work/tools/model-conversion/models/yolo11n/yolo11n_fp32.xml` (kept by `tools/model-conversion/convert_models.sh`)
- Better accuracy
- Lower throughput
- Use for: accuracy-critical applications

#### INT8 Model (`-int8` flag)
- Path: `/home/dlstreamer/work/collateral/models/detection/yolov11n_640x640/INT8/yolo11n.xml` (placed by `tools/model-conversion/convert_models.sh`)
- Quantized for performance
- 1.5-2x higher throughput
- Use for: high-density deployments

#### Custom Model (`-m` flag)
Override with your own OpenVINO model:

```bash
./run_pipeline_benchmark.sh -n 32 -P 4 -d GPU.0 -b 4 -a \
  -m /path/to/custom_model.xml
```

### Multi-Process Execution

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

### GPU Monitoring

GPU monitoring is off by default. Add `-M` to enable it (requires sudo):

#### Metrics Collected (xpu-smi)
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

#### Visualization
Plots are automatically generated when benchmark completes:
- **gpu_metrics_main.png**: 8 primary metrics
- **gpu_metrics_engines.png**: 10 engine-specific metrics
