using System;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using Faro.Core;

namespace Faro.Daemon;

public partial class App : Application
{
    Mutex? mutex;
    NoticeManager? manager;
    Tray? tray;
    PipeServer? server;

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        mutex = new Mutex(true, @"Local\faro-daemon-" + Environment.UserName, out var first);
        if (!first) { Shutdown(); return; }

        DispatcherUnhandledException += (_, ex) => { FaroPaths.WriteLog("UI: " + ex.Exception); ex.Handled = true; };
        TaskScheduler.UnobservedTaskException += (_, ex) => { FaroPaths.WriteLog("task: " + ex.Exception); ex.SetObserved(); };

        manager = new NoticeManager();
        tray = new Tray(manager, Quit);
        server = new PipeServer(async req =>
        {
            var inner = await Dispatcher.InvokeAsync(() => manager.Handle(req));
            return await inner;
        });
        manager.StopRequested += Quit;
        server.Start();
        FaroPaths.WriteLog("daemon iniciado");
    }

    void Quit()
    {
        tray?.Dispose();
        FaroPaths.WriteLog("daemon detenido");
        Shutdown();
    }

    protected override void OnExit(ExitEventArgs e)
    {
        tray?.Dispose();
        mutex?.Dispose();
        base.OnExit(e);
    }
}
