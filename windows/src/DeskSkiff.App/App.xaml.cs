using System.Windows;
using Microsoft.Web.WebView2.Core;

namespace DeskSkiff.App;

public partial class App : Application
{
    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        try { _ = CoreWebView2Environment.GetAvailableBrowserVersionString(); }
        catch (WebView2RuntimeNotFoundException)
        {
            MessageBox.Show("DeskSkiff needs the Microsoft Edge WebView2 Runtime. Install it from " +
                            "https://go.microsoft.com/fwlink/p/?LinkId=2124703 and open DeskSkiff again.",
                            "DeskSkiff", MessageBoxButton.OK, MessageBoxImage.Warning);
            Shutdown();
            return;
        }
        new global::DeskSkiff.App.MainWindow(global::DeskSkiff.App.MainWindow.Request.Default).Show();
    }
}
