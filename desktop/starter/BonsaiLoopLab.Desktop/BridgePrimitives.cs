using System.IO;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using System.Diagnostics;
using System.Text.Json;
using System.Text.Json.Nodes;
namespace BonsaiLoopLab.Desktop;
// Proposed seam; map to existing scheduler and validated schema before using with real data.
public sealed record UiCommand(int SchemaVersion,Guid CommandId,string WorkspaceId,string? CampaignId,string? ExpectedWorkerGeneration,long? ExpectedStateVersion,DateTimeOffset IssuedAt,string Verb,JsonObject Payload);
public sealed record UiAck(Guid CommandId,bool Accepted,string? CampaignId,string? Reason,long? StateVersion);
public static class BridgePrimitives
{
    private static readonly JsonSerializerOptions JsonOptions = new(){PropertyNamingPolicy=JsonNamingPolicy.SnakeCaseLower,WriteIndented=true};
    // Use only for an already validated UI-owned destination on the same volume; do not overwrite immutable evidence.
    public static async Task PublishNewJsonAsync<T>(string directory,string leaf,T value,CancellationToken ct)
    {
        if(string.IsNullOrWhiteSpace(leaf)||Path.GetFileName(leaf)!=leaf||leaf is "." or ".."||leaf.IndexOfAny(Path.GetInvalidFileNameChars())>=0) throw new ArgumentException("Invalid filename");
        Directory.CreateDirectory(directory);
        var final=Path.Combine(directory,leaf);
        var temp=Path.Combine(directory,"."+Guid.NewGuid().ToString("N")+".tmp");
        try {
            await using(var stream=new FileStream(temp,FileMode.CreateNew,FileAccess.Write,FileShare.None,4096,FileOptions.Asynchronous)){
                await JsonSerializer.SerializeAsync(stream,value,JsonOptions,ct).ConfigureAwait(false); await stream.FlushAsync(ct).ConfigureAwait(false); stream.Flush(true);
            }
            ct.ThrowIfCancellationRequested(); File.Move(temp,final,false);
        } finally { if(File.Exists(temp)) File.Delete(temp); }
    }
    // Safe argv construction reference. Caller MUST verify absolute fixed script from trusted install, schema, ACL, root and identity.
    public static ProcessStartInfo FixedPowerShellScript(string powershellExe,string verifiedScript,string workingDir,IEnumerable<string> args)
    {
        if(!Path.IsPathFullyQualified(powershellExe)||!Path.IsPathFullyQualified(verifiedScript))throw new ArgumentException("Absolute paths required");
        var psi=new ProcessStartInfo(powershellExe){UseShellExecute=false,CreateNoWindow=true,WorkingDirectory=workingDir,RedirectStandardOutput=true,RedirectStandardError=true};
        foreach(var a in new[]{"-NoLogo","-NoProfile","-NonInteractive","-File",verifiedScript}) psi.ArgumentList.Add(a);
        foreach(var a in args) psi.ArgumentList.Add(a); return psi;
    }
    public static double? RelativeDelta(double? candidate,double? baseline) { if(candidate is not double c || baseline is not double b || !double.IsFinite(c) || !double.IsFinite(b) || b == 0) return null; var d=(c-b)/b*100; return double.IsFinite(d)?d:null; }
    public static double? PercentagePoints(int? candidatePass,int candidateTotal,int? referencePass,int referenceTotal) => candidatePass is int c && referencePass is int r && candidateTotal>0 && referenceTotal>0 && c>=0 && c<=candidateTotal && r>=0 && r<=referenceTotal ? 100.0*c/candidateTotal-100.0*r/referenceTotal:null;
    // The calling comparison engine must establish matched conditions BEFORE calculating deltas.
}
