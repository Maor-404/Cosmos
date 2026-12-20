# ANTIGRAVITY.md — Cosmos Gen3 Fork (`sysCOSMOSd` & Plugins)

Read and follow `CLAUDE.md` first for all upstream Cosmos Gen3 conventions, Makefile targets, `Directory.Build.props` multi-targeting (`net10.0` / `net11.0`), and `.editorconfig` rules. Everything below defines **this fork's additions and overrides**.

## 1. Attribution & License
- Preserve the upstream **BSD 3-Clause** `LICENSE` and copyright headers verbatim.
- Credit `CosmosOS/Cosmos` (Gen3 / `valentinbreiz/nativeaot-patcher`) prominently in `README.md`.
- Note AI-assisted development clearly in docs/commits where appropriate.

## 2. Target Platform & Language Policy
- Target the **`gen3`** branch only (NativeAOT, .NET SDK 11.0.100+, Limine bootloader, `x64` / `ARM64`).
- **Kernel & Core OS:** C# (NativeAOT-safe, zero reflection, no runtime `Assembly.LoadFrom`). Follow `CosmosKernelTargetFrameworks` (`net10.0` / `net11.0`) for kernel libraries; tools target `net10.0`.
- **Low-Level / Performance Modules:** C, Assembly (`YASM` for x64 / `GAS` for ARM64), Rust, or Zig compiled to flat C-ABI static libraries (`.a`) linked via `[LibraryImport]` / `[UnmanagedCallersOnly]`.
- **No Python inside the kernel or runtime.** Host-side build/test scripts only.

## 3. Fork MSBuild Feature Switches
Add alongside existing switches in `src/Cosmos.Sdk/Sdk/` (default `true` unless experimental):
- `CosmosEnableSysCosmosd` — Enables PID 1 `sysCOSMOSd` init boot & `/run/syscosmosd.sock` IPC.
- `CosmosEnablePluginSystem` — Enables compile-time `[CosmosPlugin]` source-generated registration.
- `CosmosEnableRealFs` — Enables `cosmos.fs.real` (`exFAT`, read-only `NTFS`/`ext4`) plugins.

## 4. Core Fork Architecture (Mapped to Repo Paths)

### A. Real PID 1 Init System (`sysCOSMOSd`)
- Runs as **PID 1** (default `/sbin/sysCOSMOSd`), swappable via boot/kernel `init=` parameter.
- Manages unit configs from `/etc/syscosmosd/units/` (`.service`, `.mount`, `.target`).
- Handles Ring 3 ELF64 / sandboxed `.wasm` process spawning, zombie reaping, crash-restart policies, and dependency-ordered targets (`sysinit.target` -> `vfs.target` -> `multi-user.target` / `graphical.target` / `rescue.target`).
- Controlled via standalone `cosctl` over `/run/syscosmosd.sock` with a fixed-size ring-buffer logger (`cosmos-journald`).

### B. Zero-Reflection Plugin System (`ICosmosPlugin`)
- Compile-time discovery via `[CosmosPlugin]` + C# Source Generator so NativeAOT trims unused plugins.
- One-way NuGet dependency graph only (`Cosmos.Kernel.Core` <- `SysCosmosd.Core` <- `Plugin.Package`); never introduce circular references.
- Hook directly into existing Gen3 seams rather than duplicating them:
  - `cosmos.fs.real` -> `src/Cosmos.Kernel.System/FileSystem/` (`VfsManager` + `IBlockDevice`).
  - `cosmos.gpu.blit` -> `src/Cosmos.Kernel.HAL/Devices/Display/` (`IDisplay`, `FirmwareDisplay`) & `DisplayManager`.
  - `cosmos.driver.c-bridge` -> `src/Cosmos.Kernel.HAL/DriverKit/` (`Driver`, `DeviceBinding`, `Resources/`).
  - `cosmos.audio.mixer` -> Lock-free multi-stream PCM mixer over Intel HD Audio.
  - `cosmos.wasm.userland` -> Sandboxed WASM runtime managed as `sysCOSMOSd` services.
  - `cosmos.net.rescue` -> Serial/Telnet crash-dump and recovery shell (`rescue.target`).

## 5. Workflow Rules for Remote Agents
- Never edit upstream `CLAUDE.md` directly—keep fork-specific rules in `ANTIGRAVITY.md`.
- Work on dedicated feature branches off `gen3` (never commit straight to `gen3`).
- Use `make build`, `make run`, and `make test KERNEL=<Suite>` (x64 & ARM64) to verify changes.
- Add kernel test suites under `tests/Kernels/` for new fork subsystems (e.g., `SysCosmosd`, `Plugins`).
- Keep `unsafe` / raw pointers out of higher layers—prefer `MemoryBlock` (from `Cosmos.Kernel.Core/Memory/`), `Span<T>`, `ReadOnlySpan<byte>`, and blittable structs.
