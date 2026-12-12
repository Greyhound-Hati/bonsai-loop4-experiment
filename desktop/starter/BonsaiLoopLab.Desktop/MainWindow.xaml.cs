using System.Windows;
using System.Windows.Controls;
using System.Windows.Automation;
namespace BonsaiLoopLab.Desktop;
public partial class MainWindow : Window
{
    private static readonly (string Name,string Description)[] Pages = [
        ("Overview","Latest campaign, hardware freshness and next actions."),("Configurations","Profile library, layer editor, runtime controls and immutable revisions."),
        ("Tests","Versioned test catalogue, splits, fixtures and suite selection."),("Experiments","Goal, variations, tests, safety and preflight."),
        ("Runs","Independent worker state, queue and durable command receipts."),("Results","Comparable matched evidence, quality, speed and per-case detail."),
        ("Diagnostics","Incident inbox, correlation IDs, raw log and reproduction."),("Settings","Workspace inventory, resource targets, storage and preferences.")];
    public MainWindow()
    {
        InitializeComponent();
        foreach(var page in Pages)
        {
            var button=new Button { Content=page.Name,Tag=page.Name };
            button.SetResourceReference(StyleProperty,"NavButton");
            AutomationProperties.SetName(button,page.Name);
            button.Click += (_,_)=>Navigate(page.Name,page.Description);
            Navigation.Children.Add(button);
        }
        Navigate(Pages[0].Name,Pages[0].Description);
    }
    private void Navigate(string name,string description)
    {
        PageTitle.Text=name; Crumb.Text="Loop Lab / "+name; Description.Text=description;
        Placeholder.Text="Native view pending — "+name;
    }
}
