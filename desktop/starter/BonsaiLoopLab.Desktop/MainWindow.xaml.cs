using System.IO;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Controls;

namespace BonsaiLoopLab.Desktop;

public partial class MainWindow : Window
{
    private static readonly JsonSerializerOptions Pretty = new() { WriteIndented = true };
    private readonly LabGateway gateway = new();
    private readonly CancellationTokenSource lifetime = new();
    private JsonNode? catalog;
    private JsonNode? review;
    private string? approvedPlan;
    private bool operating;
    private bool unknownOutcome;
    private bool? workerBusy;
    private sealed record CampaignChoice(string Id, string Title);
    private sealed record ResultRow(string Configuration, string State, string Coverage, string Score, double? PairedGainPp, double? DecodeTokensPerSecond, int? SampledPeakVramMiB);

    public MainWindow()
    {
        InitializeComponent();
        Loaded += async (_, _) => await Guarded(Connect);
        Closed += (_, _) => { lifetime.Cancel(); gateway.Dispose(); lifetime.Dispose(); };
    }

    private async Task Connect()
    {
        var args = Environment.GetCommandLineArgs().Skip(1).ToArray();
        var installed = args.SequenceEqual(new[]{"--accepted-local-installation"},StringComparer.Ordinal);
        var root = installed ? @"F:\Bonsai-Loop4\v0.2.0"
           : args.Length == 2 && args[0] == "--preview-kit" ? args[1]
           : throw new InvalidOperationException("For no-GPU development preview, supply --preview-kit <Bonsai source checkout>. Installed operation is gated on separate local acceptance.");
        await gateway.Connect(root, !installed, lifetime.Token);
        catalog = await gateway.Catalog(lifetime.Token);
        Research.Text = "Candidates only. Unverified capabilities cannot be selected." + Environment.NewLine + (catalog["research_candidates"] is JsonArray candidates ? PrettyPrint(candidates) : "No capability record available.");
        SetupDraft();
        await RefreshCampaigns();
        StatusLine.Text = gateway.PreviewOnly ? "Source preview · GPU commands disabled" : "Verified local bridge · no inference launches until approved";
    }

    private static string TextValue(JsonNode? n) => n is null ? "—" : n is JsonValue v && v.TryGetValue<string>(out string? s) ? s ?? "—" : n.ToJsonString();
    private static double? Number(JsonNode? n) => n is JsonValue v && v.TryGetValue<double>(out var x) && double.IsFinite(x) ? x : null;
    private static string PrettyPrint(JsonNode n) => n.ToJsonString(Pretty);
    private string? Selected => CampaignSelector.SelectedValue as string;
    private bool Confirmed => Approval.IsChecked == true;

    private void SetupDraft()
    {
        var reference = catalog?["profiles"]?.AsArray().FirstOrDefault(p => TextValue(p?["name"]) == "reference")?["profile"]?.DeepClone()
           ?? throw new InvalidDataException("Reference profile unavailable.");
        var draft = JsonNode.Parse("""
        {"schema_version":1,"title":"Bonsai paired screen","strategy":"fixed","base":null,"profiles":["loop4"],"ranges":[],"passes":[2],"strengths":[0.125],"modes":["residual"],"contrasts":[0],"decay":false,"variations":[],"max_configurations":1,"suites":["screening"],"split":"screen","variants":1,"repeats":1,"seed":42,"max_tokens":256,"thinking":"default","context_targets":[2048],"max_hours":2,"timeout_seconds":180,"cooldown_seconds":10,"logging":"standard","storage_mib":256,"keep_awake":false,"retain":1,"baseline_drift":true}
        """)!.AsObject();
        draft["base"] = reference;
        Draft.Text = PrettyPrint(draft);
    }

    private JsonObject ReadDraft() => JsonNode.Parse(Draft.Text)?.AsObject() ?? throw new InvalidDataException("Campaign draft must be an object.");
    private void UpdateControls()
    {
        if (StartButton is null || StopButton is null || ResumeButton is null || Approval is null || Draft is null) return;
        bool live = catalog is not null && !gateway.PreviewOnly && !operating && !unknownOutcome;
        var state = TextValue(review?["status"]);
        bool selected = Selected is string id && TextValue(review?["id"]) == id;
        StartButton.IsEnabled = live && workerBusy == false && Confirmed && approvedPlan is not null && approvedPlan == Draft.Text;
        StopButton.IsEnabled = live && selected && state == "running" && TextValue(review?["worker_alive"]) == "true";
        ResumeButton.IsEnabled = live && selected && state == "paused" && workerBusy == false && review?["hard_stop"] is null;
    }
    private void DraftChanged(object s, TextChangedEventArgs e)
    {
        approvedPlan = null;
        if (Approval is not null) Approval.IsChecked = false;
        UpdateControls();
    }
    private void ApprovalChanged(object s, RoutedEventArgs e) => UpdateControls();
    private async void LoadDraft(object s, RoutedEventArgs e) => await Guarded(() => { SetupDraft(); return Task.CompletedTask; });
    private async void ValidateDraft(object s, RoutedEventArgs e) => await Guarded(async () =>
    {
        var snapshot = Draft.Text;
        var receipt = await gateway.Preview(ReadDraft(), lifetime.Token);
        Plan.Text = PrettyPrint(receipt);
        approvedPlan = Draft.Text == snapshot ? snapshot : null;
        StatusLine.Text = "Plan validated by the benchmark worker. Review candidate rejections and the request count.";
    });
    private async Task Guarded(Func<Task> work)
    {
        if (operating) return;
        operating = true; UpdateControls();
        try { await work(); }
        catch (OperationCanceledException) when (lifetime.IsCancellationRequested) { }
        catch (Exception ex) { StatusLine.Text = ex.Message; }
        finally { operating = false; UpdateControls(); }
    }
    private async Task RefreshCampaigns()
    {
        var wanted = Selected;
        var result = await gateway.Campaigns(lifetime.Token);
        workerBusy = result["busy"]?.GetValue<bool>();
        CampaignSelector.ItemsSource = result["campaigns"]?.AsArray().Select(c => new CampaignChoice(TextValue(c?["id"]), $"{TextValue(c?["title"])} · {TextValue(c?["status"])}")).ToArray();
        if (wanted is not null) CampaignSelector.SelectedValue = wanted;
        if (CampaignSelector.SelectedIndex < 0 && CampaignSelector.Items.Count > 0) CampaignSelector.SelectedIndex = 0;
        await ReadReview();
        unknownOutcome = false;
    }
    private async Task ReadReview()
    {
        string? id = Selected;
        review = null;
        if (id is null)
        {
            Results.ItemsSource = Array.Empty<ResultRow>();
            Incidents.Text = "No campaign selected.";
            Chart.Children.Clear();
            return;
        }
        var fresh = await gateway.Review(id, lifetime.Token);
        if (Selected != id) return;
        review = fresh;
        workerBusy = fresh["busy"]?.GetValue<bool>();
        Incidents.Text = fresh["recent_incidents"] is JsonArray a && a.Count != 0 ? PrettyPrint(a) : "No recorded incidents for this campaign.";
        Chart.Children.Clear();
        Chart.Children.Add(new TextBlock { Text = "Paired correctness gain (percentage points) · measured common cases only; partial coverage is not ranked", TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0,0,0,6) });
        var rows = new List<ResultRow>();
        var entries = fresh["state"]?["entries"]?.AsArray() ?? new JsonArray();
        foreach (var e in entries)
        {
            var sum = e?["summary"]?["all"];
            var gain = Number(sum?["paired_delta"]) * 100;
            var count = Number(sum?["paired"]);
            var planned = Number(sum?["planned_scored"]);
            var name = TextValue(e?["name"]);
            var coverage = count is > 0 ? $"{count:0} matched / {planned:0} planned" : "Not paired";
            rows.Add(new(name,TextValue(e?["status"]),coverage,$"{TextValue(sum?["correct"])} / {TextValue(sum?["scored"])}",gain,Number(sum?["decode_tps"]),(int?)Number(e?["gpu"]?["peak_vram"])));
            if (gain is double pp && count is > 0)
            {
                Chart.Children.Add(new TextBlock { Text = $"{name}: {pp:+0.0;-0.0;0.0} pp · {coverage}" });
                Chart.Children.Add(new ProgressBar { Height=8, Value=Math.Min(100, Math.Abs(pp)), Margin=new Thickness(0,1,0,8), IsHitTestVisible=false });
            }
        }
        Results.ItemsSource = rows;
    }
    private async void RefreshRuns(object s,RoutedEventArgs e) => await Guarded(RefreshCampaigns);
    private async void CampaignSelected(object s,SelectionChangedEventArgs e) => await Guarded(ReadReview);
    private async void StartCampaign(object s,RoutedEventArgs e)
    {
        if (!StartButton.IsEnabled) return;
        await Guarded(async () =>
        {
            var draft = ReadDraft(); Approval.IsChecked = false; approvedPlan = null;
            unknownOutcome = true;
            var ack = await gateway.Start(draft,lifetime.Token);
            StatusLine.Text = "Campaign accepted by the bridge. Check the worker state before leaving it unattended.";
            await RefreshCampaigns();
            CampaignSelector.SelectedValue = TextValue(ack["id"]);
            await ReadReview();
        });
    }
    private async void StopCampaign(object s,RoutedEventArgs e)
    {
        if (!StopButton.IsEnabled || Selected is not string id) return;
        if (MessageBox.Show("Request safe stop for this campaign? Incomplete evidence will be retained.","Bonsai Loop Lab",MessageBoxButton.YesNo) != MessageBoxResult.Yes) return;
        await Guarded(async () => { unknownOutcome=true; await gateway.Stop(id,lifetime.Token); await RefreshCampaigns(); });
    }
    private async void ResumeCampaign(object s,RoutedEventArgs e)
    {
        if (!ResumeButton.IsEnabled || Selected is not string id) return;
        if (MessageBox.Show("Resume this approved isolated campaign? Confirm that its hardware and watchdog acceptance are still valid.","Bonsai Loop Lab",MessageBoxButton.YesNo) != MessageBoxResult.Yes) return;
        await Guarded(async () => { unknownOutcome=true; await gateway.Resume(id,lifetime.Token); await RefreshCampaigns(); });
    }
}
