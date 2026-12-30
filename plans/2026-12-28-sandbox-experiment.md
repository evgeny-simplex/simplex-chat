# Pictures in a sandbox against master: the experiment

The cost of decoding and encoding pictures in the WebAssembly sandbox of `cbits/media-sandbox`, measured against master's code under equal conditions.
The numbers are reported without a threshold; the decision to continue the sandbox is made from them.
Nothing of this branch is merged: it holds the harness, its scripts and its raw results.

## 1. Matrix

| Operation | Sources | Sides |
|---|---|---|
| Send a picked picture: the image preview within 14,000 characters and the picture within 261,120 bytes, as the apps prepare them | JPEG 1280×960, 4032×3024, 8064×6048<br>PNG 1179×2556 screenshot, 4032×3024<br>WebP 1280×960, 4032×3024 | master<br>sandbox, new instance |
| Show in a chat row, at the size master decodes there | JPEG and PNG of 261,120 bytes, as master sends them<br>WebP 1600×1200<br>JPEG 4032×3024 | master<br>sandbox, new instance<br>sandbox, instance reset in place<br>sandbox, instance reused with its state |
| Show full screen, at full size within 4320 px | as the chat row | as the chat row |
| Show an image preview | JPEG preview and PNG preview with transparency, as master makes them | as the chat row |
| Play an animation, all frames | GIF 480×360, 50 frames<br>animated WebP 480×360, 50 frames | master<br>sandbox, one instance |

Conditions:

| Device | Conditions |
|---|---|
| Pixel 8a (Device Farm) | main thread<br>background thread<br>background thread on little cores (cpu0–3)<br>background thread on the big core (cpu8) |
| iPhone 14 (Device Farm) | main thread<br>background thread, default QoS<br>background thread, QoS background<br>background thread, QoS user-interactive |
| Linux x86-64 (CI) | main thread<br>background thread |
| macOS Arm (CI) | as the iPhone |

Sending runs on background threads only.
A side without a master path is run alone and marked: WebP on desktop, animated WebP on desktop, master's iOS animated WebP shown as its first frame.

## 2. Method

- A group is one operation, one source and one condition, with all its sides.
- The sides run in alternating blocks, in mirrored order: 3 s blocks for showing, 5 s blocks for sending.
- The order of the groups is shuffled with a fixed seed, written with the results.
- A group starts when the thermal status is 0 and the hottest CPU sensor is within 1 °C of its value at the start of the run.
- The first block of each side is discarded.
- Each side runs until the 95% confidence interval of its mean is within ±5% of the mean, with at least 30 operations for showing and 10 for sending, and at most 60 operations for showing and 20 for sending, or 60 s per side.
- An operation that ran on a core outside its condition is excluded and counted.
- 5% of the groups run again at the end of the run.
- Peak memory: one process per side and source, under the background condition.

## 3. Equal conditions

- One build of the core contains both pipelines:
  master's `Image.hs`, restored to `src/Simplex/Chat/Image.hs`, behind `chat_bench_master_*` exports with the semantics of master's `chat_resize_image*`;
  and the sandbox's exports of the branch.
- The harness sets the calling thread's placement; `chat_bench_configure` makes the sandbox's worker take the caller's placement on each call, and switches off the host's own hint.
- With the caller's placement, the time limits of a sandbox call are measured in the worker's processor time,
  without its input reads, and only a cap of 60 s per call is measured in elapsed time (ep, 29 Dec).
- With the caller's placement, the worker also takes the caller's scheduling policy and RT priority;
  a call whose worker did not take the caller's placement is counted.
- Both sides read their input inside the timer, and decode to the same output size.
- Showing decodes to pixels in memory: drawing and GPU upload are excluded on both sides.

## 4. C interface of the harness

```c
// placement: 0 as the branch; 1 the worker takes the caller's affinity, uclamp, nice, policy, RT priority and QoS, without the host's hint,
// and each call's limits are measured in the worker's CPU time, with a cap of 60 s of elapsed time
// instances: 0 a new instance per picture; 1 one instance reset in place; 2 one instance reused with its state
void chat_bench_configure(int placement, int instances);

// Linux and Android: the calling thread's CPU affinity, 0 for all CPUs; Apple: the QoS class, 0 default
int chat_bench_set_thread(uint64_t cpu_mask, int qos);
int chat_bench_current_cpu(void);
int64_t chat_bench_thread_cpu_ns(void);
int64_t chat_bench_process_cpu_ns(void);
int64_t chat_bench_peak_memory(void);
int chat_bench_reset_peak_memory(void);
// Apple: the process's energy from proc_pid_rusage, -1 elsewhere
int64_t chat_bench_energy_nj(void);
// totals since the start: instances created, ns creating them, ns freeing them, ns of the workers' CPU time
void chat_bench_sandbox_totals(int64_t totals[4]);
// since the previous call, of the calls with the caller's placement: the calls, the calls whose worker did not take it
// (on Linux and Android: whose affinity, policy, nice, RT priority or uclamp, read by the worker, differ from the caller's),
// the CPUs where a worker started or ended a call (bit i for CPU i), the CPU where the last call ended
void chat_bench_sandbox_calls(int64_t calls[4]);
// JSON of a no-op call from the calling thread: placement, status, misplaced, on Linux and Android errno,
// the errno of the worker's setpriority, sched_setaffinity and sched_setattr, 0 when it succeeded, and caller and worker,
// each with policy, nice, rt_priority, util_min, util_max, cpus, cgroup and cpu on Linux and Android, qos, relative_priority and cpu on Apple
char *chat_bench_sandbox_placement(void);
// JSON of the sandbox's C compilation: optimized, optimized_for_size, memory, target, compiler
char *chat_bench_sandbox_build(void);

// master's pipeline, as master's chat_resize_image, chat_resize_image_uri, chat_resize_image_file and chat_resize_image_file_uri
char *chat_bench_master_resize_image(char *data, int len, int maxSize, int png);
char *chat_bench_master_resize_image_uri(char *data, int len, int maxSize);
char *chat_bench_master_resize_image_file(char *path, int maxSize, int png);
char *chat_bench_master_resize_image_file_uri(char *path, int maxSize);
```

## 5. Components

```mermaid
flowchart LR
  subgraph Core["core of this branch"]
    MI["Image.hs<br>master's pipeline"]
    SB["sandbox exports"]
    BC["bench.c<br>placement, clocks, memory"]
    H["host.c<br>placement copy, instance modes"]
  end
  subgraph Harness
    K["Kotlin runner<br>Android, desktop"]
    S["Swift runner<br>iOS"]
  end
  subgraph Runs
    DF["Device Farm<br>Pixel 8a, iPhone 14"]
    CI["CI<br>Linux x86-64, macOS Arm"]
  end
  A["analysis<br>tables, energy, report"]
  K --> MI & SB & BC
  S --> MI & SB & BC
  SB --> H
  DF --> K & S
  CI --> K
  K --> A
  S --> A
```

| Component | Files |
|---|---|
| Master's pipeline in the core | src/Simplex/Chat/Image.hs (moved from tests), src/Simplex/Chat/Mobile/Bench.hs, simplex-chat.cabal |
| Harness C functions | cbits/bench.c, apps/ios/SimpleXChat/SimpleX.h, the JNI files of apps/multiplatform/common/src/commonMain/cpp |
| Placement copy, instance modes, instance times | cbits/media-sandbox/host.c, host.h, the module's state release for reuse |
| Kotlin runner and master's sides | apps/multiplatform/common/src/benchTest, androidTest and desktopTest PictureBenchTest.kt |
| Swift runner and master's sides | apps/ios, behind the compile condition PICTURE_BENCH, with a UI test that starts it |
| Device Farm | scripts/ci/device-farm: packages, test specs, Perfetto configuration |
| Analysis | scripts/ci/picture-experiment.py |

## 6. Results

Each operation is one line of tab-separated values:

```
device
run
group
operation
source
condition
side
block
index
excluded
wall_ns
thread_cpu_ns
process_cpu_ns
worker_cpu_ns
instance_ns
cpu
temperature_c
output_width
output_height
output_bytes
started_boottime_ns
```

Each block is one line with its start and end in CLOCK_BOOTTIME, so that the Pixel's power rails are summed per block.
The analysis reports per side n, mean, standard deviation, the 95% interval of the mean, median, 90th percentile, minimum and maximum,
processor time, peak memory and energy per operation, and per comparison the ratio of means with its 95% interval from resampled blocks.

## 7. Order of work

```mermaid
flowchart LR
  P["probes"] --> C["core: interface"]
  C --> K["Kotlin runner"]
  C --> S["Swift runner"]
  C --> D["Device Farm and CI"]
  K & S & D --> R["review of the harness"]
  R --> X["runs"]
  X --> Q["check of the raw data"]
  Q --> T["report"]
```
