# Native developer preview

The WPF development client uses the existing Bonsai bench loopback host, not a second scheduler or GPU process. With the .NET 10 SDK on Windows, use this **only** for source/UI review (no GPU):
```powershell
dotnet run --project ./desktop/starter/BonsaiLoopLab.Desktop/BonsaiLoopLab.Desktop.csproj -- --preview-kit $PWD.Path
```
The client opens a single trusted repository-local host, validates or reviews the draft and reads that worker's actual campaign output. The selected Bonsai identity is fixed. The native client is not yet a redistributable, hardware-qualified package. The browser preview remains useful for host tests and support.
