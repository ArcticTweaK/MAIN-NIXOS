// Runs before the Main of a C# program that is started for debugging: tells the
// editor its number and waits until the debugger holds it. That way the program
// keeps a normal terminal, where it can ask for input.
using System;
using System.Diagnostics;
using System.IO;
using System.Threading;

internal class StartupHook
{
    public static void Initialize()
    {
        var note = Environment.GetEnvironmentVariable("GENESIS_WAIT");
        Environment.SetEnvironmentVariable("DOTNET_STARTUP_HOOKS", null); // not for what it starts itself
        Environment.SetEnvironmentVariable("GENESIS_WAIT", null);
        if (string.IsNullOrEmpty(note))
            return;
        File.WriteAllText(note + ".new", Environment.ProcessId.ToString());
        File.Move(note + ".new", note);
        for (var waited = Stopwatch.StartNew(); !Debugger.IsAttached && waited.Elapsed.TotalSeconds < 30;)
            Thread.Sleep(10);
    }
}
