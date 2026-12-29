# Dependency notices

Native components include spdlog 1.17.0 and bundled fmt 12.1.0. Generated input method outlines use Noto Sans CJK SC 2.004, © Google / Adobe, SIL OFL 1.1. The native build uses Windows components. Jinc Battery (based on Octans) and AirFlash are not bundled in this desktop release. No MiSans font files are included. See also ACKNOWLEDGMENTS.md.

## Managed dependencies from the Windows x64 lock file

This inventory includes build-only packages. Notice files are preserved from the corresponding packages or upstream licenses. Microsoft components retain their respective license terms. Serilog and the listed sinks are published under Apache-2.0 by their respective contributors.

| Package | Version | Notice or follow-up |
| --- | --- | --- |
| MessageFormat | 8.0.0 | MessageFormat.txt |
| Microsoft.WindowsAppSDK.WinUI | 2.6.4 | Microsoft.WindowsAppSDK.WinUI-license.txt, Microsoft.WindowsAppSDK.WinUI-NOTICE.txt |
| Serilog | 4.4.2 | Apache-2.0.txt |
| Serilog.Sinks.Debug | 3.0.1 | Apache-2.0.txt |
| Serilog.Sinks.File | 8.0.0 | Apache-2.0.txt |
| Microsoft.Web.WebView2 | 1.0.3719.77 | Microsoft.Web.WebView2-LICENSE.txt, Microsoft.Web.WebView2-NOTICE.txt |
| Microsoft.Windows.SDK.BuildTools | 10.0.26100.4654 | Build tool, no executable from this package bundled |
| Microsoft.Windows.SDK.BuildTools.MSIX | 1.7.251221100 | Microsoft.Windows.SDK.BuildTools.MSIX-NOTICE.txt, Microsoft.Windows.SDK.BuildTools.MSIX-sdk_license.txt |
| Microsoft.WindowsAppSDK.Base | 2.6.4 | Microsoft.WindowsAppSDK.Base-license.txt, Microsoft.WindowsAppSDK.Base-NOTICE.txt |
| Microsoft.WindowsAppSDK.Foundation | 2.6.4 | Microsoft.WindowsAppSDK.Foundation-license.txt |
| Microsoft.WindowsAppSDK.InteractiveExperiences | 2.6.4 | Microsoft.WindowsAppSDK.InteractiveExperiences-license.txt |

## Additional Windows x64 runtime inventory

- Microsoft.NETCore.App.Runtime.win-x64 10.0.16. License and third-party notices are in this directory.
- [Microsoft.Windows.SDK.NET.Ref 10.0.26100.57](https://www.nuget.org/packages/Microsoft.Windows.SDK.NET.Ref/10.0.26100.57) supplies Microsoft.Windows.SDK.NET.dll and WinRT.Runtime.dll. See Windows-SDK-NET-terms.txt, CsWinRT-MIT.txt and [Microsoft's clarification](https://github.com/microsoft/WindowsAppSDK/issues/4361).
- Microsoft Windows App SDK components remain subject to their package terms, including section 3 on distribution.
- The installer uses Inno Setup. Its license is included here.

The Windows SDK terms were extracted from the [RTF linked by the NuGet package](https://aka.ms/WinSDKLicenseURL). See [Microsoft REDIST.TXT](https://learn.microsoft.com/en-us/legal/windows-sdk/redist#microsoftwindowssdknetref) for the WinRT projections. The Windows App SDK runtime files are deployed by NuGet and covered by section 3 of Microsoft.WindowsAppSDK.WinUI-license.txt. Redistributors must review these conditions. The application installer presents both sets of terms before installation.

Win2D is not included. Generic icons and illustrative layouts are original jinc drawings. The historical upstream credits are retained for attribution.
