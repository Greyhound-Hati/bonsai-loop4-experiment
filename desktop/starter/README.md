# Native implementation starter (revision 2)
The desktop project is an additive WPF shell with process software rendering, high-contrast dictionary, theme, icon, navigation placeholders and bridge helpers. It does not contain real editor, scheduler or result views and never starts a runtime. `BonsaiLoopLab.Core` gives independent command gating, checked workload and comparison/Pareto logic; `BonsaiLoopLab.Core.Checks` is an offline console test project. The HTML is a design reference, not a shipping WebView. Use actual backend contracts before wiring commands.

On an authorised Windows developer/CI environment with pinned compatible .NET SDK, from starter directory:
```powershell
dotnet run --project .\BonsaiLoopLab.Core.Checks\BonsaiLoopLab.Core.Checks.csproj -c Release
dotnet build .\BonsaiLoopLab.Desktop\BonsaiLoopLab.Desktop.csproj -c Release
```
Only after all applicable gates, publish to isolated TEST directory (verify actual support/licensing of the chosen SDK, runtime and target Windows version):
```powershell
dotnet publish .\BonsaiLoopLab.Desktop\BonsaiLoopLab.Desktop.csproj -c Release -r win-x64 --self-contained true -o <versioned-TEST-directory>
```
The angle-bracket directory is a placeholder, not a literal command argument. Run `Create-TestShortcut.ps1 -Exe <verified-versioned-exe> -Icon <installed-ico> -WhatIf` before creating. Never point shortcut at downloaded ZIP/temp. No overwrite existing launcher. Preserve licenses. Native compilation, high contrast, DPI, resource measurement and actual adapter are unverified here. No live model tests from scaffold. Bridge is not a full security boundary; enforce path ownership, allowed script/args, ACL and reparse safety, bounded drains, durable command receipts. Worker independently validates everything. No UI child lifetime coupling.
