using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.ComponentModel;
namespace BonsaiLoopLab.Desktop;
public static class Program
{
    [STAThread] public static void Main()
    {
        // Force software mode BEFORE creating any Window or HwndSource.
        RenderOptions.ProcessRenderMode = RenderMode.SoftwareOnly;
        var app = new Application { ShutdownMode = ShutdownMode.OnMainWindowClose };
        ResourceDictionary? palette = null;
        void ApplyTheme()
        {
            var next = new ResourceDictionary { Source = new Uri(SystemParameters.HighContrast ? "HighContrast.xaml" : "Theme.xaml", UriKind.Relative) };
            if(palette is not null) app.Resources.MergedDictionaries.Remove(palette);
            app.Resources.MergedDictionaries.Add(next); palette=next;
        }
        ApplyTheme();
        PropertyChangedEventHandler handler = (_, e) => { if(e.PropertyName == nameof(SystemParameters.HighContrast)) app.Dispatcher.BeginInvoke(new Action(ApplyTheme)); };
        SystemParameters.StaticPropertyChanged += handler;
        try { app.Run(new MainWindow()); }
        finally { SystemParameters.StaticPropertyChanged -= handler; }
    }
}
