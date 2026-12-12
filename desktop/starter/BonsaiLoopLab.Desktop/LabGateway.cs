using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace BonsaiLoopLab.Desktop;

// One backend, one campaign worker. This just adapts its fixed loopback API.
internal sealed class LabGateway : IDisposable
{
    private static readonly Uri Origin = new("http://127.0.0.1:18082/");
    private static readonly Regex TokenLine = new(@"^Benchmark Lab \(loopback only\): http://127\.0\.0\.1:18082/#([a-f0-9]{64})$", RegexOptions.CultureInvariant);
    private readonly HttpClient http = new(new HttpClientHandler
    {
        AllowAutoRedirect = false,
        UseProxy = false,
        UseCookies = false,
        AutomaticDecompression = DecompressionMethods.None
    }) { BaseAddress = Origin, Timeout = TimeSpan.FromSeconds(15), MaxResponseContentBufferSize = 32 * 1024 * 1024 };
    private Process? bridge;
    internal bool PreviewOnly { get; private set; }

    internal async Task Connect(string root, bool previewOnly, CancellationToken ct)
    {
        if (bridge is not null) throw new InvalidOperationException("The local bridge was already started.");
        root = Path.GetFullPath(root);
        PreviewOnly = previewOnly;
        if (!previewOnly && !string.Equals(root.TrimEnd(Path.DirectorySeparatorChar), @"F:\Bonsai-Loop4\v0.2.0", StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("An approved isolated V2 install is required.");
        var benchmark = Path.Combine(root, "benchmark-lab");
        var script = Path.Combine(benchmark, "Start-BenchmarkLab.ps1");
        AssertOrdinaryPath(script);
        // Development preview trusts only the local checkout explicitly supplied by its developer;
        // it disables live actions on both sides. Detached live executable must use the installed manifest.
        if (!previewOnly)
        {
            var manifest = Path.Combine(root, "SHA256SUMS.json"); AssertOrdinaryPath(manifest);
            if (new FileInfo(manifest).Length > 4_000_000) throw new InvalidDataException("Manifest exceeds the supported envelope.");
            using var doc = JsonDocument.Parse(File.ReadAllText(manifest));
            var pinned = doc.RootElement.EnumerateArray().Where(o => o.GetProperty("path").GetString() == "benchmark-lab/Start-BenchmarkLab.ps1").ToArray();
            if (pinned.Length != 1 || !string.Equals(pinned[0].GetProperty("sha256").GetString(), ShaFile(script), StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("The installed bridge script does not match the V2 manifest.");
        }
        var pwsh = Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe");
        var argv = previewOnly ? new[] { "-NoBrowser", "-PreviewOnly" } : new[] { "-NoBrowser" };
        var psi = BridgePrimitives.FixedPowerShellScript(pwsh, script, benchmark, argv);
        var token = new TaskCompletionSource<string>(TaskCreationOptions.RunContinuationsAsynchronously);
        var err = new StringBuilder();
        var p = new Process { StartInfo = psi, EnableRaisingEvents = true };
        p.OutputDataReceived += (_, e) =>
        {
            var m = TokenLine.Match(e.Data ?? "");
            if (m.Success) token.TrySetResult(m.Groups[1].Value);
        };
        p.ErrorDataReceived += (_, e) =>
        {
            if (e.Data is not string line) return;
            lock (err) if (err.Length < 4096) err.AppendLine(line[..Math.Min(line.Length, 1024)]);
        };
        p.Exited += (_, _) =>
        {
            lock (err) token.TrySetException(new InvalidOperationException("Local bridge exited: " + err));
        };
        try
        {
            if (!p.Start()) throw new InvalidOperationException("Could not start the local bridge.");
            bridge = p;
            p.BeginOutputReadLine(); p.BeginErrorReadLine();
            http.DefaultRequestHeaders.Add("X-Lab-Token", await token.Task.WaitAsync(TimeSpan.FromSeconds(30), ct));
        }
        catch { if (bridge is null) p.Dispose(); else StopBridge(); throw; }
    }

    private static string ShaFile(string path)
    {
        using var stream = File.OpenRead(path);
        return Convert.ToHexString(SHA256.HashData(stream)).ToLowerInvariant();
    }

    private static void AssertOrdinaryPath(string path)
    {
        FileSystemInfo? item = new FileInfo(path);
        if (!item.Exists) throw new FileNotFoundException("Missing bridge source or manifest.", path);
        while (item is not null)
        {
            if ((item.Attributes & FileAttributes.ReparsePoint) != 0) throw new InvalidDataException("Reparse points are not supported.");
            item = item is FileInfo f ? f.Directory : ((DirectoryInfo)item).Parent;
        }
    }

    internal Task<JsonNode> Catalog(CancellationToken ct) => Call("api/catalog", null, ct);
    internal Task<JsonNode> Campaigns(CancellationToken ct) => Call("api/campaigns", null, ct);
    internal Task<JsonNode> Review(string id, CancellationToken ct) => Call("api/review?id=" + Id(id), null, ct);
    internal Task<JsonNode> Preview(JsonObject draft, CancellationToken ct) => Call("api/preview", draft, ct);
    internal Task<JsonNode> Start(JsonObject draft, CancellationToken ct) => Live("api/start", new JsonObject { ["settings"] = draft.DeepClone(), ["approved"] = true }, ct);
    internal Task<JsonNode> Stop(string id, CancellationToken ct) => Live("api/stop", new JsonObject { ["id"] = ValidId(id) }, ct);
    internal Task<JsonNode> Resume(string id, CancellationToken ct) => Live("api/resume", new JsonObject { ["id"] = ValidId(id), ["approved"] = true }, ct);
    private Task<JsonNode> Live(string path, JsonObject payload, CancellationToken ct)
        => PreviewOnly ? throw new InvalidOperationException("Preview does not allow commands.") : Call(path, payload, ct);
    private static string ValidId(string id) => Regex.IsMatch(id, "^campaign-[0-9]{8}T[0-9]{9}Z-[a-f0-9]{8}$", RegexOptions.CultureInvariant)
        ? id : throw new InvalidDataException("Invalid campaign identity.");
    private static string Id(string val) => Uri.EscapeDataString(ValidId(val));
    private async Task<JsonNode> Call(string path, JsonObject? payload, CancellationToken ct)
    {
        using var req = new HttpRequestMessage(payload is null ? HttpMethod.Get : HttpMethod.Post, path);
        if (payload is not null)
        {
            req.Headers.Add("Origin", "http://127.0.0.1:18082");
            req.Content = new StringContent(payload.ToJsonString(), Encoding.UTF8, "application/json");
        }
        using var res = await http.SendAsync(req, ct);
        var raw = await res.Content.ReadAsStringAsync(ct);
        var obj = JsonNode.Parse(raw);
        if (!res.IsSuccessStatusCode) throw new InvalidOperationException(obj?["error"]?.GetValue<string>() ?? $"Local bridge returned {(int)res.StatusCode}.");
        return obj ?? throw new InvalidDataException("Missing response object.");
    }
    private void StopBridge()
    {
        if (bridge is not Process p) return;
        bridge = null;
        // Don't stop the separately owned campaign worker on GUI closure.
        try { if (!p.HasExited) p.Kill(entireProcessTree: false); } catch (InvalidOperationException) { }
        finally { p.Dispose(); }
    }
    public void Dispose() { StopBridge(); http.Dispose(); }
}
