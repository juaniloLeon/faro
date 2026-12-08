using System;
using System.IO;
using System.IO.Pipes;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;
using System.Text.Json;
using System.Threading.Tasks;
using Faro.Core;

namespace Faro.Daemon;

/// <summary>Servidor de named pipe solo accesible para el usuario actual. Una línea JSON por petición.</summary>
sealed class PipeServer(Func<FaroRequest, Task<FaroResponse>> handler)
{
    static readonly UTF8Encoding Utf8 = new(false);

    /// <summary>Propietario y único acceso: el SID del usuario (igual elevado o no). Sin acceso por red.</summary>
    static readonly PipeSecurity Security = BuildSecurity();

    static PipeSecurity BuildSecurity()
    {
        var user = WindowsIdentity.GetCurrent().User!;
        var s = new PipeSecurity();
        s.SetOwner(user);
        s.SetAccessRuleProtection(isProtected: true, preserveInheritance: false);
        s.AddAccessRule(new PipeAccessRule(new SecurityIdentifier(WellKnownSidType.NetworkSid, null),
            PipeAccessRights.FullControl, AccessControlType.Deny));
        s.AddAccessRule(new PipeAccessRule(user, PipeAccessRights.FullControl, AccessControlType.Allow));
        return s;
    }

    public void Start() => Task.Run(Loop);

    async Task Loop()
    {
        while (true)
        {
            NamedPipeServerStream pipe;
            try
            {
                // No usamos PipeOptions.CurrentUserOnly: el propietario por defecto de un proceso elevado es
                // BUILTIN\Administrators, y eso impedía conectar entre procesos elevados y no elevados.
                pipe = NamedPipeServerStreamAcl.Create(FaroPaths.PipeName, PipeDirection.InOut,
                    NamedPipeServerStream.MaxAllowedServerInstances, PipeTransmissionMode.Byte,
                    PipeOptions.Asynchronous, 0, 0, Security);
                await pipe.WaitForConnectionAsync();
            }
            catch (Exception e)
            {
                FaroPaths.WriteLog("pipe: " + e.Message);
                await Task.Delay(1000);
                continue;
            }
            _ = Task.Run(() => Serve(pipe));
        }
    }

    async Task Serve(NamedPipeServerStream pipe)
    {
        await using (pipe)
        {
            try
            {
                using var r = new StreamReader(pipe, Utf8, false, 4096, leaveOpen: true);
                await using var w = new StreamWriter(pipe, Utf8, 4096, leaveOpen: true) { AutoFlush = true };
                var line = await r.ReadLineAsync();
                if (line is null) return;
                var req = JsonSerializer.Deserialize<FaroRequest>(line, FaroJson.Opts) ?? new FaroRequest();
                FaroResponse resp;
                try { resp = await handler(req); }
                catch (Exception e) { resp = FaroResponse.Fail(e.Message); }
                await w.WriteLineAsync(JsonSerializer.Serialize(resp, FaroJson.Opts));
            }
            catch (Exception e) { FaroPaths.WriteLog("serve: " + e.Message); }
        }
    }
}
