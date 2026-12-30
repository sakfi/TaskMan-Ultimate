# 📜 Changelog

All notable changes to **TaskMan Ultimate** are documented in this file.
The release workflow automatically extracts the latest matching version section from this file for GitHub Release notes.

## v2.4.0

• Added global zero-slop interactive column resizing (draggable right-edge splitters, col-resize cursor, double-click reset, horizontal scroll viewport, and persisted column widths) across all 12 data tables.
• Upgraded Windows process identification with multi-step Win32 fallback resolution (QueryFullProcessImageNameW, CreateToolhelp32Snapshot, well-known kernel/system PID mapping, native version.dll PE metadata, and hosted Windows services lookup) eliminating generic "Process <PID>" entries.
• Enriched the Processes right-hand Details panel with Friendly Name, Executable, Company, Process Type / Protection badge, Parent Process, User / Session, Hosted Services, Copy/Open Path actions, Command Line, restriction notice, and UTF-8 encoding fixes.
• Upgraded the Disk Space tab into a WizTree-class Disk Space Visualizer featuring a background Win32 NTFS Master File Table (MFT) scanner (with fast FindFirstFileExW fallback), frosted-glass capacity cards, resizable Folder Tree & File Types panels, and a 60fps Squarified 2.5D Cushion Treemap with zoom breadcrumbs, cross-highlighting, and Explorer/Properties/Delete context actions.
• Expanded automated test suite to 43/43 passing tests with 0 analyzer issues.

## v2.3

• Added Argus-inspired 5-card live Overview Sparkline Band (CPU, Memory, Disk, Network, GPU) above the Processes table.
• Added collapsible right-hand Details Pane in Processes (This PC hardware overview when idle; per-process CPU/Memory mini-sparklines and quick controls when a process is selected).
• Added native Win32 Suspend/Resume Process (ntdll.dll), Windows 11 Efficiency Mode (EcoQoS), Automatic Process Rules engine, Resource Leak alerts, Loaded Modules (DLLs) inspector, and Memory Dump (.dmp) creation.
• Added Apps / Tree / Flat List view switcher, Hide System Processes filter, Ctrl+Click multi-select batch actions, hover-to-pause sorting, and Argus-style bottom status bar.
• Added identical 12-action right-click context menu to GPU & AI Inspector process rows.
• Added native Windows Drag-and-Drop File Lock Hunter (WM_DROPFILES + Windows Restart Manager rstrtmgr.dll).
• Added Check for Updates auto-updater button on the About page (fetches latest GitHub Release and installs automatically).
• Added Run New Task (Normal / Admin), Restart Windows Explorer, Always-on-Top pin, Top/Side navigation toggle, and Ctrl+1–9 page shortcuts.
• Expanded automated test suite to 35/35 passing tests with 0 analyzer issues.

## v2.2.0

• Added Windows Task Manager-style Processes columns (CPU, Memory, Disk, Network, GPU, VRAM, Power usage, Power usage trend) with live aggregate % headers and 5-tier heatmap shading.
• Added native Win32 GetProcessIoCounters FFI for per-process Disk (MB/s) and Network (Mbps) telemetry plus composite Power usage & trend scoring.
• Added Columns & Heatmap Shading toggle picker to the Processes toolbar.
• Fixed NVIDIA GPU fan speed reporting with direct nvml.dll FFI (per-fan %, real RPM, and Zero-RPM idle status).
• Added Cooling & Fan Speeds panel in Thermals & Sensors displaying GPU fans, CPU Cooler, Chassis fans, and WMI hardware fan sensors (LibreHardwareMonitor / OpenHardwareMonitor / Win32_Fan).

## v2.1.0

• Ported gputaskman WDDM per-process GPU & VRAM telemetry via native dxgi.dll and pdh.dll FFI (Dedicated VRAM, Shared Spill, Committed, Estimated Paged, and 3D/Compute/Copy/Video engines).
• Added dedicated GPU & AI Inspector view with runtime DLL fingerprinting (CUDA, cuDNN, llama.cpp, ggml, PyTorch, TensorRT, ONNX RT, DirectML, HIP, Vulkan, D3D12, D3D11, NVENC).
• Added local GGUF v1/v2/v3 header parser, Ollama/llama.cpp server log buffer probing, Hugging Face / LM Studio / Ollama model store name resolution, and GPU Snapshot Diffing.
• Added GPU % / VRAM logging and streaming JSONL export to Flight Recorder 2.0.

## v2.0.1

• Switched Windows Release & Installer GitHub Actions workflow to manual dispatch with dynamic release tag and artifact naming.
• Updated README documentation, dynamic hardware telemetry details, and shell integration instructions.

## v2.0.0

• Initial PRO release with Flutter Desktop + Win32 C-FFI telemetry, dynamic CPU/GPU hardware prober, IFEO Task Manager shell replacement, Named Mutex single-instance guard, Flight Recorder 2.0, Network Intelligence, and customizable skins.
