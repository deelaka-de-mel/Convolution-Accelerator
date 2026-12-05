# Mandatory System Safety and Resource Management

Apply the following constraints throughout this project. These requirements take priority over task completion.

## 1. Host System

My laptop has:
- Windows 11 / Ubuntu dual boot
- 16 GB DDR5 RAM, 15.4 GB usable
- NVIDIA RTX 3050 Laptop GPU, 6 GB VRAM
- NVMe SSD

During a previous RTL project, Quartus TimeQuest (`quartus_sta.exe`) consumed 47.84 GiB of virtual memory while analyzing a 64-bit unrolled restoring divider. This caused Windows memory exhaustion, a Desktop Window Manager crash, a black screen and a forced shutdown. An embedded controller reset was required to recover the laptop.

Prevent this from happening again.

## 2. Resource Limits

Enforce the following limits for all synthesis, simulation, fitting, implementation and timing-analysis tasks:

| Resource | Limit |
|---|---|
| Concurrent EDA jobs | 1 |
| Processing threads per job | 2 |
| Process-tree committed memory budget | 6 GiB |
| Minimum available RAM before launching | 4 GiB |
| Minimum available RAM during execution | 3 GiB |
| System commit warning threshold | 65% |
| System commit termination threshold | 75% |
| Resource monitoring interval | 1 second |
| Default compilation timeout | 20 minutes |
| Automatic retries after resource failures | Disabled |

Request my approval before increasing any of these limits.

## 3. Enforced Resource Monitoring

Before executing any potentially resource-intensive task:

- Implement or reuse a resource-monitoring watchdog.
- Monitor the entire process tree, including child processes.
- Monitor available physical RAM, committed memory, system commit limit, process memory consumption and execution time.
- On Windows, use a Windows Job Object to enforce the process-tree memory limit at the operating system level.
- On Linux, use an appropriate enforceable memory limit, such as cgroups v2, where available.
- Do not rely solely on periodic memory polling.
- If reliable resource enforcement cannot be established, pause resource-intensive execution and inform me.

Test the watchdog using a harmless, bounded workload before running EDA tools. Do not deliberately exhaust system memory during testing.

## 4. EDA Tool Configuration

For Quartus, limit parallel processing using:

```tcl
set_global_assignment -name NUM_PARALLEL_PROCESSORS 2
```

For Vivado, limit thread usage using:

```tcl
set_param general.maxThreads 2
```

For other tools, use their equivalent supported resource-limiting options.

Do not execute multiple synthesis, implementation or simulation jobs simultaneously.

Separate synthesis, fitting, implementation and timing analysis into independently monitored stages where practical.

## 5. RTL-Specific Precautions

Inspect the RTL before compiling it. Identify structures that could result in excessive hardware generation or resource consumption, including:

- Large combinational arithmetic structures.
- Fully unrolled loops.
- Deep combinational dependency chains.
- Large multipliers and dividers.
- Large systolic arrays.
- Excessively large register arrays.
- Nested generate loops.
- Large inferred memories.
- Accidental combinational loops.
- Excessively detailed simulation waveform dumps.

Start with smaller parameter configurations and increase complexity gradually.

Request my explicit approval before executing particularly resource-intensive configurations, including large combinational arithmetic cores and 64-bit or 128-bit unrolled architectures.

Avoid exhaustive timing-path enumeration, unnecessarily detailed reports and unlimited simulation runs.

Every testbench must have a simulation timeout or maximum cycle count.

## 6. Emergency Termination

Immediately stop the active job if:

- Available physical RAM falls below the configured threshold.
- System committed memory exceeds the termination threshold.
- The process tree exceeds its memory budget.
- The execution timeout is reached.
- The process exhibits uncontrolled resource growth.

Terminate only the process tree launched by your execution script.

Never terminate unrelated applications, system processes, desktop managers or operating system services.

Do not automatically retry a resource-limited experiment.

## 7. Preserve Progress

Make the workflow resumable.

- Save results immediately after every successful stage.
- Preserve synthesis, utilization, timing and simulation reports.
- Record peak memory usage and execution time.
- Maintain execution logs and checkpoints.
- Skip successfully completed experiments when resuming.
- Preserve failed runs for investigation.
- Do not delete existing source files or valid results.
- Do not fabricate missing measurements.

If synthesis or fitting succeeds but timing analysis fails, retain the successful results and mark timing as resource-limited.

## 8. Restrictions

Do not automatically:

- Modify virtual memory or swap settings.
- Change BIOS settings.
- Modify graphics drivers.
- Disable operating system services.
- Change system security settings.
- Restart or shut down the computer.
- Terminate unrelated applications.
- Bypass resource limits to complete an experiment.

## 9. Execution Workflow

Follow this order:

1. Inspect the repository and understand the task.
2. Identify potentially resource-intensive operations.
3. Check available system resources.
4. Implement or reuse and validate resource protection.
5. Perform lightweight RTL implementation and verification.
6. Run small-scale experiments.
7. Review resource consumption before increasing complexity.
8. Save all results and checkpoints.
9. Report incomplete or resource-limited experiments accurately.

If sufficient resources are unavailable, continue lightweight tasks such as RTL development, code review, testbench preparation, documentation and report writing instead of attempting a dangerous compilation.

System stability is more important than completing every experiment. Never bypass these requirements simply to finish the assigned task.
