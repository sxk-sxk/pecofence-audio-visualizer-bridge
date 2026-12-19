# PecoFence Audio Visualizer Bridge

Zero-dependency Windows WASAPI Loopback HTTP bridge (`127.0.0.1:18765`) for the **Audio Visualizer** plugin in [PecoFence](https://github.com/DayuanJiang/PecoFence).

## How to Run

### Option A — Standalone (double-click)
1. Click **Code → Download ZIP** and extract **all files** into one folder (`audio-bridge.ps1` must be in the same folder as the launcher).
2. Double-click **`start-bridge.vbs`** (or **`start-bridge.bat`**) — the bridge runs silently in the background with no console window, and the plugin status in PecoFence switches to **LIVE** within 1–2 seconds.
3. *(Optional)* To start automatically with Windows, press `Win + R`, type `shell:startup`, and place a shortcut to `start-bridge.vbs` inside that folder.

### Option B — Inside PecoFence as a Streamable Script (auto-starts with PecoFence)
1. Open **PecoFence → Settings → Tools → Custom script → Choose script…** and select **`audio-bridge.ps1`**.
2. PecoFence starts the bridge automatically whenever PecoFence runs and stops it on exit. You can roll up the small status fence into its title bar.

## What It Does

- Captures real-time Windows system playback audio via native **WASAPI Loopback** (`IMMDeviceEnumerator` / `IAudioClient` / `IAudioCaptureClient`) using built-in Windows PowerShell + .NET (no external libraries).
- Computes a 1024-point Hann-windowed FFT into 32 logarithmic frequency bands (45 Hz – 14 kHz).
- Listens **only on `127.0.0.1:18765`** (loopback, not accessible from the network):
  - `GET /fft` — returns `{"s": 0|1, "c": "<latest-cover>", "v": [0..255 x32]}`
  - `GET /cover/<name>` — returns the cached album cover from PecoFence's `plugins-data` folder for the TrapNation visualizer style.
