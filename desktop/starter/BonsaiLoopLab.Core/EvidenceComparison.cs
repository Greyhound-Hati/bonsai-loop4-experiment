namespace BonsaiLoopLab.Core;

// This projection requires existing backend provenance/eligibility validation first.
// A conditions identifier MUST encode all non-varied controls; do not make a UI-specific hash.
public sealed record CaseKey(string FixtureHash, string CaseId, string Split, string ScorerVersion, long Seed, int Repeat, string ConditionsId);
public enum Outcome { Scored, TechnicalFailure, Skipped, Cancelled, Interrupted }
public sealed record Attempt(CaseKey Key, Outcome Outcome, bool? Correct, double? DecodeTokensPerSecond, double? EndToEndSeconds);
public sealed record Coverage(int Planned, int Scored, int TechnicalFailures, int OtherUnscored, int Missing);
public sealed record MetricPair(int Count, double? CandidateMean, double? ReferenceMean, double? RelativeDeltaPercent);
public sealed record Comparison(Coverage Candidate, Coverage Reference, int Matched, int Wins, int Losses, int Ties, double? CandidateQuality, double? ReferenceQuality, double? DeltaPercentagePoints, MetricPair Decode, MetricPair Latency);
public static class EvidenceComparison
{
    public static Comparison Compare(IEnumerable<CaseKey> plannedKeys, IEnumerable<Attempt> candidate, IEnumerable<Attempt> baseline)
    {
        var keys = plannedKeys.ToArray();
        if (keys.Length == 0 || keys.Distinct().Count() != keys.Length) throw new ArgumentException("Expected unique nonempty authoritative planned case keys.");
        var keySet = keys.ToHashSet();
        var c = Index(candidate, keySet); var b = Index(baseline, keySet);
        var pairs = keys.Where(k => c.TryGetValue(k, out var a) && b.TryGetValue(k, out var z) && IsScored(a) && IsScored(z)).Select(k => (C: c[k], B: b[k])).ToArray();
        var n = pairs.Length; int wins = pairs.Count(p => p.C.Correct == true && p.B.Correct == false); int losses = pairs.Count(p => p.C.Correct == false && p.B.Correct == true);
        double? cq = n == 0 ? null : 100d * pairs.Count(p => p.C.Correct == true) / n;
        double? bq = n == 0 ? null : 100d * pairs.Count(p => p.B.Correct == true) / n;
        return new(Cover(c, keys.Length), Cover(b, keys.Length), n, wins, losses, n-wins-losses, cq, bq, n == 0 ? null : 100d * (wins-losses) / n, Metric(pairs.Select(p => (p.C.DecodeTokensPerSecond,p.B.DecodeTokensPerSecond)), true), Metric(pairs.Select(p => (p.C.EndToEndSeconds,p.B.EndToEndSeconds)), false));
    }
    private static Dictionary<CaseKey,Attempt> Index(IEnumerable<Attempt> values, HashSet<CaseKey> keys)
    {
        var d = new Dictionary<CaseKey,Attempt>();
        foreach (var a in values)
        {
            if (!keys.Contains(a.Key)) throw new ArgumentException("Attempt outside planned cohort. Filter explicitly at the adapter and report exclusions.");
            if ((a.Outcome == Outcome.Scored) != a.Correct.HasValue) throw new ArgumentException("Invalid scorer/outcome contract.");
            if (!d.TryAdd(a.Key, a)) throw new ArgumentException("Duplicate attempt key. Resolve retry policy explicitly; never choose the best retry.");
        }
        return d;
    }
    private static bool IsScored(Attempt a) => a.Outcome == Outcome.Scored && a.Correct.HasValue;
    private static Coverage Cover(Dictionary<CaseKey,Attempt> d,int planned) => new(planned,d.Values.Count(IsScored),d.Values.Count(x=>x.Outcome==Outcome.TechnicalFailure),d.Values.Count(x=>x.Outcome is not (Outcome.Scored or Outcome.TechnicalFailure)),planned-d.Count);
    private static bool Valid(double? value,bool positive) => value is double d && double.IsFinite(d) && (positive ? d > 0 : d >= 0);
    private static MetricPair Metric(IEnumerable<(double? C,double? B)> input, bool positive)
    {
        var values=input.Where(p=>Valid(p.C,positive)&&Valid(p.B,positive)).ToArray();
        if(values.Length==0)return new(0,null,null,null);
        double c=values.Average(p=>p.C!.Value), b=values.Average(p=>p.B!.Value);
        if(!double.IsFinite(c)||!double.IsFinite(b))return new(values.Length,null,null,null);
        double? rel=b>0?(c-b)/b*100:null;
        if(rel is double r&&!double.IsFinite(r))rel=null;
        return new(values.Length,c,b,rel);
    }
}
public sealed record FrontierPoint(string ConfigurationId,string CohortId,int Planned,int Matched,int MetricMatched,double? Quality,double? Throughput);
public static class Pareto
{
    // Use only after declaring the objectives and comparing each candidate on the same fixed cohort.
    public static IReadOnlySet<string> Efficient(IEnumerable<FrontierPoint> points)
    {
        var all=points.ToArray();
        if(all.Select(x=>x.CohortId).Distinct(StringComparer.Ordinal).Count()>1)throw new ArgumentException("Different comparison cohorts.");
        if(all.Select(x=>x.ConfigurationId).Distinct(StringComparer.Ordinal).Count()!=all.Length)throw new ArgumentException("Duplicate configuration.");
        var valid=all.Where(p=>p.Planned>0&&p.Matched==p.Planned&&p.MetricMatched==p.Planned&&p.Quality is double q&&double.IsFinite(q)&&q>=0&&q<=100&&p.Throughput is double t&&double.IsFinite(t)&&t>0).ToArray();
        if(valid.Select(p=>p.Planned).Distinct().Count()>1)throw new ArgumentException("Different planned denominators.");
        return valid.Where(a=>!valid.Any(b=>b.Quality!.Value>=a.Quality!.Value&&b.Throughput!.Value>=a.Throughput!.Value&&(b.Quality.Value>a.Quality.Value||b.Throughput.Value>a.Throughput.Value))).Select(p=>p.ConfigurationId).ToHashSet(StringComparer.Ordinal);
    }
}
