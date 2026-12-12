namespace BonsaiLoopLab.Core;

// UI-only permission projection. The scheduler must independently validate every command.
public enum WorkerState { Unknown, Idle, Ready, Queued, Starting, Running, PauseRequested, Paused, ResumeRequested, StopRequested, Stopping, Finalizing, Completed, CompletedWithErrors, Failed, Interrupted, Stopped }
public enum Verb { Start, Pause, Resume, Stop }
public sealed record WorkerView(WorkerState State, bool Fresh, bool Compatible, string? Generation, long? Version, string? CampaignId, bool PendingCommand);
public sealed record PlanApproval(string? DraftHash, string? ReceiptHash, bool ReceiptCurrent, bool Blockers, bool OwnerApproved);
public sealed record Decision(bool Allowed, string Reason);
public static class CommandPolicy
{
    public static Decision CanExecute(Verb verb, WorkerView w, PlanApproval? plan = null)
    {
        if (!w.Compatible) return No("Worker protocol is incompatible.");
        if (!w.Fresh) return No("Worker state is stale or disconnected; reconcile first.");
        if (w.PendingCommand) return No("A command is awaiting acknowledgement or reconciliation.");
        if (verb == Verb.Start)
        {
            if (w.State is not (WorkerState.Idle or WorkerState.Ready or WorkerState.Completed or WorkerState.CompletedWithErrors or WorkerState.Stopped or WorkerState.Failed or WorkerState.Interrupted)) return No("An active or unknown campaign blocks start.");
            if (plan is null || string.IsNullOrWhiteSpace(plan.DraftHash) || string.IsNullOrWhiteSpace(plan.ReceiptHash) || !plan.ReceiptCurrent || !String.Equals(plan.DraftHash, plan.ReceiptHash, StringComparison.Ordinal) || plan.Blockers || !plan.OwnerApproved) return No("Run preflight on this exact plan and explicitly approve it.");
            return Yes();
        }
        if (string.IsNullOrWhiteSpace(w.CampaignId) || string.IsNullOrWhiteSpace(w.Generation) || w.Version is null or < 0) return No("Missing authoritative worker identity or state version.");
        return verb switch
        {
            Verb.Pause when w.State == WorkerState.Running => Yes(),
            Verb.Resume when w.State == WorkerState.Paused => Yes(),
            Verb.Stop when w.State is WorkerState.Queued or WorkerState.Starting or WorkerState.Running or WorkerState.PauseRequested or WorkerState.Paused or WorkerState.ResumeRequested => Yes(),
            _ => No("Action is unavailable in the current state.")
        };
    }
    private static Decision No(string reason) => new(false, reason);
    private static Decision Yes() => new(true, "");
}

public sealed record Workload(long Configurations, long UniqueCases, long Repeats, long Attempts, double? EstimatedSeconds);
public static class WorkloadMath
{
    // Inputs from authoritative plan expansion, never from product of raw grid inputs.
    public static Workload Calculate(long uniqueConfigurations, long uniqueCases, long repeats, double? secondsPerAttempt, double? startupSeconds)
    {
        if (uniqueConfigurations <= 0 || uniqueCases <= 0 || repeats <= 0) throw new ArgumentOutOfRangeException(nameof(uniqueConfigurations));
        long attempts = checked(checked(uniqueConfigurations * uniqueCases) * repeats);
        double? estimate = null;
        if (secondsPerAttempt is double s && startupSeconds is double l && double.IsFinite(s) && double.IsFinite(l) && s >= 0 && l >= 0)
        {
            var value = attempts * s + uniqueConfigurations * l;
            if (double.IsFinite(value)) estimate = value;
        }
        return new(uniqueConfigurations, uniqueCases, repeats, attempts, estimate);
    }
}
