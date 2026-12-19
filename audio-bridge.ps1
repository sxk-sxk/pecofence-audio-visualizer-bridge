# <pecofence.type>streamable</pecofence.type>
# M3 Dot Visualizer — Windows WASAPI Loopback HTTP Bridge (127.0.0.1:18765)
# Без внешних зависимостей. Работает и как standalone (start-bridge.vbs/.bat), и как streamable-скрипт PecoFence.

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = 'Stop'

$csharp = @'
using System;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

namespace M3AudioBridge
{
    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    internal class MMDeviceEnumeratorComObject { }

    [Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IMMDeviceEnumerator
    {
        int EnumAudioEndpoints(int dataFlow, int dwStateMask, out IntPtr ppDevices);
        int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice ppDevice);
    }

    [Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IMMDevice
    {
        int Activate(ref Guid iid, uint dwClsCtx, IntPtr pActivationParams, [MarshalAs(UnmanagedType.IUnknown)] out object ppInterface);
    }

    [Guid("1CB9AD4C-DBFA-4c32-B178-C2F568A703B2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioClient
    {
        int Initialize(int shareMode, uint streamFlags, long hnsBufferDuration, long hnsPeriodicity, IntPtr pFormat, IntPtr audioSessionGuid);
        int GetBufferSize(out uint pNumBufferFrames);
        int GetStreamLatency(out long phnsLatency);
        int GetCurrentPadding(out uint pNumPaddingFrames);
        int IsFormatSupported(int shareMode, IntPtr pFormat, out IntPtr ppClosestMatch);
        int GetMixFormat(out IntPtr ppDeviceFormat);
        int GetDevicePeriod(out long phnsDefaultDevicePeriod, out long phnsMinimumDevicePeriod);
        int Start();
        int Stop();
        int Reset();
        int SetEventHandle(IntPtr eventHandle);
        int GetService(ref Guid riid, [MarshalAs(UnmanagedType.IUnknown)] out object ppv);
    }

    [Guid("C8ADBD64-E71E-48a0-A4DE-185C395CD317"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioCaptureClient
    {
        int GetBuffer(out IntPtr ppData, out uint pNumFramesToRead, out uint pdwFlags, out ulong pu64DevicePosition, out ulong pu64QPCPosition);
        int ReleaseBuffer(uint numFramesRead);
        int GetNextPacketSize(out uint pNumFramesInNextPacket);
    }

    public class LoopbackCapture : IDisposable
    {
        private static readonly Guid IID_IAudioClient = new Guid("1CB9AD4C-DBFA-4c32-B178-C2F568A703B2");
        private static readonly Guid IID_IAudioCaptureClient = new Guid("C8ADBD64-E71E-48a0-A4DE-185C395CD317");
        private static readonly Guid SUBTYPE_IEEE_FLOAT = new Guid("00000003-0000-0010-8000-00aa00389b71");

        private const uint CLSCTX_ALL = 23;
        private const int AUDCLNT_SHAREMODE_SHARED = 0;
        private const uint AUDCLNT_STREAMFLAGS_LOOPBACK = 0x00020000;
        private const uint AUDCLNT_BUFFERFLAGS_SILENT = 0x2;

        private IMMDeviceEnumerator _enumerator;
        private IMMDevice _device;
        private IAudioClient _audioClient;
        private IAudioCaptureClient _captureClient;

        public int SampleRate { get; private set; }
        public int Channels { get; private set; }
        public int BitsPerSample { get; private set; }
        public bool IsFloat { get; private set; }

        public bool Init()
        {
            Cleanup();
            try
            {
                _enumerator = (IMMDeviceEnumerator)(new MMDeviceEnumeratorComObject());
                int hr = _enumerator.GetDefaultAudioEndpoint(0, 0, out _device);
                if (hr != 0 || _device == null) return false;

                Guid iid = IID_IAudioClient;
                object objClient;
                hr = _device.Activate(ref iid, CLSCTX_ALL, IntPtr.Zero, out objClient);
                if (hr != 0 || objClient == null) return false;
                _audioClient = (IAudioClient)objClient;

                IntPtr pFormat;
                hr = _audioClient.GetMixFormat(out pFormat);
                if (hr != 0 || pFormat == IntPtr.Zero) return false;

                try
                {
                    ushort formatTag = (ushort)Marshal.ReadInt16(pFormat, 0);
                    Channels = (ushort)Marshal.ReadInt16(pFormat, 2);
                    SampleRate = Marshal.ReadInt32(pFormat, 4);
                    BitsPerSample = (ushort)Marshal.ReadInt16(pFormat, 14);

                    if (formatTag == 3)
                    {
                        IsFloat = true;
                    }
                    else if (formatTag == 0xFFFE)
                    {
                        byte[] guidBytes = new byte[16];
                        Marshal.Copy(new IntPtr(pFormat.ToInt64() + 24), guidBytes, 0, 16);
                        IsFloat = (new Guid(guidBytes) == SUBTYPE_IEEE_FLOAT);
                    }
                    else
                    {
                        IsFloat = false;
                    }

                    long bufferDuration = 1000000;
                    hr = _audioClient.Initialize(AUDCLNT_SHAREMODE_SHARED, AUDCLNT_STREAMFLAGS_LOOPBACK, bufferDuration, 0, pFormat, IntPtr.Zero);
                    if (hr != 0) return false;
                }
                finally
                {
                    Marshal.FreeCoTaskMem(pFormat);
                }

                Guid iidCap = IID_IAudioCaptureClient;
                object objCap;
                hr = _audioClient.GetService(ref iidCap, out objCap);
                if (hr != 0 || objCap == null) return false;
                _captureClient = (IAudioCaptureClient)objCap;

                hr = _audioClient.Start();
                return hr == 0;
            }
            catch
            {
                Cleanup();
                return false;
            }
        }

        public int ReadMono(float[] ring, ref int writePos, out bool deviceLost, out float maxAmp)
        {
            deviceLost = false;
            maxAmp = 0f;
            if (_captureClient == null)
            {
                deviceLost = true;
                return 0;
            }

            uint packetLen;
            int hr = _captureClient.GetNextPacketSize(out packetLen);
            if (hr != 0)
            {
                deviceLost = true;
                return 0;
            }

            int total = 0;
            int mask = ring.Length - 1;

            while (packetLen > 0)
            {
                IntPtr pData;
                uint frames;
                uint flags;
                ulong dp, qp;

                hr = _captureClient.GetBuffer(out pData, out frames, out flags, out dp, out qp);
                if (hr != 0)
                {
                    deviceLost = true;
                    break;
                }

                bool silent = (flags & AUDCLNT_BUFFERFLAGS_SILENT) != 0;
                int count = (int)frames;

                if (silent || pData == IntPtr.Zero)
                {
                    for (int i = 0; i < count; i++)
                    {
                        ring[writePos] = 0f;
                        writePos = (writePos + 1) & mask;
                    }
                }
                else if (IsFloat && BitsPerSample == 32)
                {
                    int n = count * Channels;
                    float[] buf = new float[n];
                    Marshal.Copy(pData, buf, 0, n);
                    for (int i = 0; i < count; i++)
                    {
                        float sum = 0f;
                        int off = i * Channels;
                        for (int c = 0; c < Channels; c++) sum += buf[off + c];
                        float s = sum / Channels;
                        float a = s < 0f ? -s : s;
                        if (a > maxAmp) maxAmp = a;
                        ring[writePos] = s;
                        writePos = (writePos + 1) & mask;
                    }
                }
                else if (!IsFloat && BitsPerSample == 16)
                {
                    int n = count * Channels;
                    short[] buf = new short[n];
                    Marshal.Copy(pData, buf, 0, n);
                    for (int i = 0; i < count; i++)
                    {
                        float sum = 0f;
                        int off = i * Channels;
                        for (int c = 0; c < Channels; c++) sum += buf[off + c] / 32768f;
                        float s = sum / Channels;
                        float a = s < 0f ? -s : s;
                        if (a > maxAmp) maxAmp = a;
                        ring[writePos] = s;
                        writePos = (writePos + 1) & mask;
                    }
                }

                _captureClient.ReleaseBuffer(frames);
                total += count;

                hr = _captureClient.GetNextPacketSize(out packetLen);
                if (hr != 0)
                {
                    deviceLost = true;
                    break;
                }
            }

            return total;
        }

        private void Cleanup()
        {
            try { if (_audioClient != null) _audioClient.Stop(); } catch { }
            if (_captureClient != null) { Marshal.ReleaseComObject(_captureClient); _captureClient = null; }
            if (_audioClient != null) { Marshal.ReleaseComObject(_audioClient); _audioClient = null; }
            if (_device != null) { Marshal.ReleaseComObject(_device); _device = null; }
            if (_enumerator != null) { Marshal.ReleaseComObject(_enumerator); _enumerator = null; }
        }

        public void Dispose() { Cleanup(); }
    }

    public class BridgeServer
    {
        private const int FftSize = 1024;
        private const int Bands = 32;

        private readonly float[] _ring = new float[FftSize];
        private int _writePos = 0;
        private readonly double[] _re = new double[FftSize];
        private readonly double[] _im = new double[FftSize];
        private readonly double[] _hann = new double[FftSize];

        private volatile string _latestJson = "{\"s\":0,\"c\":\"\",\"v\":[0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0]}";
        private volatile string _latestCoverName = "";
        private volatile string _latestCoverPath = "";
        private volatile bool _running = true;

        private void RefreshLatestCover()
        {
            try
            {
                string appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
                string root = Path.Combine(Path.Combine(appData, "PecoFence"), "plugins-data");
                string[] dirs = new string[] {
                    Path.Combine(root, "audio-visualizer"), Path.Combine(root, "m3-dot-visualizer"),
                    Path.Combine(root, "now-playing")
                };

                string bestPath = "";
                DateTime bestTime = DateTime.MinValue;
                for (int d = 0; d < dirs.Length; d++)
                {
                    if (!Directory.Exists(dirs[d])) continue;
                    string[] files = Directory.GetFiles(dirs[d], "media-cover-*.*");
                    for (int i = 0; i < files.Length; i++)
                    {
                        DateTime wt = File.GetLastWriteTimeUtc(files[i]);
                        if (wt > bestTime)
                        {
                            bestTime = wt;
                            bestPath = files[i];
                        }
                    }
                }

                if (bestPath.Length > 0)
                {
                    _latestCoverPath = bestPath;
                    _latestCoverName = Path.GetFileName(bestPath);
                }
                else
                {
                    _latestCoverPath = "";
                    _latestCoverName = "";
                }
            }
            catch { }
        }

        public BridgeServer()
        {
            for (int i = 0; i < FftSize; i++)
            {
                _hann[i] = 0.5 * (1.0 - Math.Cos(2.0 * Math.PI * i / (FftSize - 1)));
            }
        }

        private void RunFft()
        {
            int n = FftSize;
            int j = 0;
            for (int i = 1; i < n; i++)
            {
                int bit = n >> 1;
                while ((j & bit) != 0) { j ^= bit; bit >>= 1; }
                j ^= bit;
                if (i < j)
                {
                    double tr = _re[i]; _re[i] = _re[j]; _re[j] = tr;
                    double ti = _im[i]; _im[i] = _im[j]; _im[j] = ti;
                }
            }
            for (int len = 2; len <= n; len <<= 1)
            {
                double ang = -2.0 * Math.PI / len;
                double wlenR = Math.Cos(ang), wlenI = Math.Sin(ang);
                int half = len >> 1;
                for (int i = 0; i < n; i += len)
                {
                    double wR = 1.0, wI = 0.0;
                    for (int k = 0; k < half; k++)
                    {
                        double uR = _re[i + k], uI = _im[i + k];
                        double vR = _re[i + k + half] * wR - _im[i + k + half] * wI;
                        double vI = _re[i + k + half] * wI + _im[i + k + half] * wR;
                        _re[i + k] = uR + vR; _im[i + k] = uI + vI;
                        _re[i + k + half] = uR - vR; _im[i + k + half] = uI - vI;
                        double nr = wR * wlenR - wI * wlenI;
                        wI = wR * wlenI + wI * wlenR;
                        wR = nr;
                    }
                }
            }
        }

        private void AudioLoop()
        {
            LoopbackCapture cap = new LoopbackCapture();
            bool ok = cap.Init();
            int reconnectTicks = 0;
            int silentTicks = 0;
            int coverTicks = 30;
            int[] outVals = new int[Bands];

            try
            {
                while (_running)
                {
                    coverTicks++;
                    if (coverTicks >= 30)
                    {
                        coverTicks = 0;
                        RefreshLatestCover();
                    }
                    if (!ok)
                    {
                        reconnectTicks++;
                        if (reconnectTicks >= 40)
                        {
                            reconnectTicks = 0;
                            ok = cap.Init();
                        }
                    }

                    bool hasSignal = false;
                    if (ok)
                    {
                        bool lost;
                        float maxAmp;
                        int read = cap.ReadMono(_ring, ref _writePos, out lost, out maxAmp);
                        if (lost)
                        {
                            ok = cap.Init();
                        }
                        else if (read > 0 && maxAmp > 0.00035f)
                        {
                            hasSignal = true;
                            silentTicks = 0;
                        }
                        else
                        {
                            silentTicks++;
                        }
                    }

                    bool active = hasSignal || silentTicks < 10;

                    if (ok && active)
                    {
                        int mask = FftSize - 1;
                        for (int i = 0; i < FftSize; i++)
                        {
                            int idx = (_writePos + i) & mask;
                            _re[i] = _ring[idx] * _hann[i];
                            _im[i] = 0.0;
                        }
                        RunFft();

                        int sr = cap.SampleRate > 0 ? cap.SampleRate : 48000;
                        double minFreq = 45.0;
                        double maxFreq = Math.Min(14000.0, sr * 0.45);
                        double logMin = Math.Log(minFreq);
                        double logMax = Math.Log(maxFreq);
                        int maxBin = FftSize / 2 - 1;

                        for (int b = 0; b < Bands; b++)
                        {
                            double f0 = Math.Exp(logMin + (logMax - logMin) * b / Bands);
                            double f1 = Math.Exp(logMin + (logMax - logMin) * (b + 1) / Bands);
                            int bin0 = Math.Max(1, (int)(f0 * FftSize / sr));
                            int bin1 = Math.Min(maxBin, Math.Max(bin0, (int)(f1 * FftSize / sr)));

                            double sum = 0.0;
                            int cnt = 0;
                            for (int k = bin0; k <= bin1; k++)
                            {
                                sum += Math.Sqrt(_re[k] * _re[k] + _im[k] * _im[k]) / (FftSize * 0.5);
                                cnt++;
                            }
                            double avg = cnt > 0 ? sum / cnt : 0.0;
                            double tilt = 0.8 + 1.3 * ((double)b / Bands);
                            double val = Math.Log10(1.0 + avg * 30.0 * tilt);
                            int iv = (int)Math.Round(Math.Max(0.0, Math.Min(1.0, val)) * 255.0);
                            outVals[b] = iv;
                        }
                    }
                    else
                    {
                        for (int b = 0; b < Bands; b++) outVals[b] = 0;
                    }

                    StringBuilder sb = new StringBuilder(220);
                    sb.Append("{\"s\":");
                    sb.Append(active ? '1' : '0');
                    sb.Append(",\"c\":\"");
                    sb.Append(_latestCoverName);
                    sb.Append("\",\"v\":[");
                    for (int b = 0; b < Bands; b++)
                    {
                        if (b > 0) sb.Append(',');
                        sb.Append(outVals[b]);
                    }
                    sb.Append("]}");
                    _latestJson = sb.ToString();

                    Thread.Sleep(16);
                }
            }
            finally
            {
                cap.Dispose();
            }
        }

        private string TryServeCoverJson(string requestText)
        {
            int firstSpace = requestText.IndexOf(' ');
            if (firstSpace < 0) return null;
            int secondSpace = requestText.IndexOf(' ', firstSpace + 1);
            if (secondSpace < 0) return null;
            string path = requestText.Substring(firstSpace + 1, secondSpace - firstSpace - 1);
            if (!path.StartsWith("/cover/")) return null;

            string name = path.Substring(7);
            int q = name.IndexOf('?');
            if (q >= 0) name = name.Substring(0, q);

            try
            {
                string appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
                string dataDir = Path.Combine(Path.Combine(Path.Combine(appData, "PecoFence"), "plugins-data"), "audio-visualizer");
                string fullPath = null;

                if (name == "latest")
                {
                    RefreshLatestCover();
                    fullPath = _latestCoverPath;
                }
                else
                {
                    if (name.Length < 5 || name.Length > 80 || !name.StartsWith("media-cover-")) return "{\"b64\":\"\"}";
                    for (int i = 0; i < name.Length; i++)
                    {
                        char ch = name[i];
                        bool ok = (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') ||
                                  (ch >= '0' && ch <= '9') || ch == '.' || ch == '_' || ch == '-';
                        if (!ok) return "{\"b64\":\"\"}";
                    }
                    fullPath = Path.Combine(dataDir, name);
                    if (!File.Exists(fullPath))
                    {
                        string npDir = Path.Combine(Path.Combine(Path.Combine(appData, "PecoFence"), "plugins-data"), "now-playing");
                        string altPath = Path.Combine(npDir, name);
                        if (File.Exists(altPath)) fullPath = altPath;
                    }
                }

                if (string.IsNullOrEmpty(fullPath) || !File.Exists(fullPath)) return "{\"b64\":\"\"}";

                string fileName = Path.GetFileName(fullPath);
                byte[] imgBytes = File.ReadAllBytes(fullPath);
                string mime = fileName.EndsWith(".jpg", StringComparison.OrdinalIgnoreCase) || fileName.EndsWith(".jpeg", StringComparison.OrdinalIgnoreCase)
                    ? "image/jpeg"
                    : "image/png";
                string b64 = Convert.ToBase64String(imgBytes);
                return "{\"name\":\"" + fileName + "\",\"mime\":\"" + mime + "\",\"b64\":\"" + b64 + "\"}";
            }
            catch
            {
                return "{\"b64\":\"\"}";
            }
        }

        private void HandleClient(object state)
        {
            TcpClient client = (TcpClient)state;
            try
            {
                client.ReceiveTimeout = 500;
                client.SendTimeout = 1000;
                using (NetworkStream ns = client.GetStream())
                {
                    byte[] reqBuf = new byte[512];
                    int n = ns.Read(reqBuf, 0, reqBuf.Length);
                    if (n <= 0) return;

                    string reqText = Encoding.ASCII.GetString(reqBuf, 0, n);
                    string coverJson = TryServeCoverJson(reqText);
                    string body = coverJson != null ? coverJson : _latestJson;
                    byte[] bodyBytes = Encoding.UTF8.GetBytes(body);
                    string header =
                        "HTTP/1.1 200 OK\r\n" +
                        "Content-Type: application/json\r\n" +
                        "Cache-Control: no-store\r\n" +
                        "Content-Length: " + bodyBytes.Length + "\r\n" +
                        "Connection: close\r\n\r\n";
                    byte[] headerBytes = Encoding.ASCII.GetBytes(header);
                    ns.Write(headerBytes, 0, headerBytes.Length);
                    ns.Write(bodyBytes, 0, bodyBytes.Length);
                }
            }
            catch { }
            finally
            {
                try { client.Close(); } catch { }
            }
        }

        public void Run(int port)
        {
            TcpListener listener = new TcpListener(IPAddress.Loopback, port);
            try
            {
                listener.Start(32);
            }
            catch (SocketException)
            {
                Console.WriteLine("~~~");
                Console.WriteLine("● Audio Bridge :18765 (already running) | color=green");
                Console.Out.Flush();
                return;
            }

            Console.WriteLine("~~~");
            Console.WriteLine("● Audio Bridge :18765 | color=green");
            Console.Out.Flush();

            Thread audioThread = new Thread(AudioLoop);
            audioThread.IsBackground = true;
            audioThread.Start();

            try
            {
                while (_running)
                {
                    TcpClient client = listener.AcceptTcpClient();
                    ThreadPool.QueueUserWorkItem(HandleClient, client);
                }
            }
            finally
            {
                _running = false;
                try { listener.Stop(); } catch { }
            }
        }
    }
}
'@

Add-Type -TypeDefinition $csharp -Language CSharp
$server = New-Object M3AudioBridge.BridgeServer
$server.Run(18765)
