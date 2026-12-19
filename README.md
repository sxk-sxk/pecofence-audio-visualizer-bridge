# PecoFence Audio Visualizer Bridge

Zero-dependency Windows WASAPI Loopback HTTP bridge (`127.0.0.1:18765`) for the **Audio Visualizer** plugin in [PecoFence](https://github.com/DayuanJiang/PecoFence).

## How to Run

1. Download or clone this repository.
2. Double-click **`start-bridge.vbs`** to start the bridge silently in the background (no console window).
3. *(Optional)* To start automatically with Windows, press `Win + R`, type `shell:startup`, and place a shortcut to `start-bridge.vbs` inside that folder.

## What It Does

- Captures real-time Windows system playback audio via native **WASAPI Loopback** (`IMMDeviceEnumerator` / `IAudioClient` / `IAudioCaptureClient`) using built-in Windows PowerShell + .NET (no external libraries).
- Computes a 1024-point Hann-windowed FFT into 32 logarithmic frequency bands (45 Hz – 14 kHz).
- Listens **only on `127.0.0.1:18765`** (loopback, not accessible from the network):
  - `GET /fft` — returns `{"s": 0|1, "c": "<latest-cover>", "v": [0..255 x32]}`
  - `GET /cover/<name>` — returns the cached album cover from PecoFence's `plugins-data` folder for the TrapNation visualizer style.
