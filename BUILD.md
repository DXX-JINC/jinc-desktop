# Windows x64 构建

准备 Visual Studio 2022 Build Tools、MSVC x64、Windows SDK 10.0.26100（含 fxc、MakeAppx、SignTool）、CMake 3.25+、Ninja、.NET 10 SDK、Python 3.11+、PowerShell 7 和 Inno Setup 6。确保 ISCC.exe 在 PATH。首次构建需要获取 NuGet 依赖与 spdlog。

在干净目录启动 x64 Developer PowerShell 7。运行以下命令前请先了解通知身份脚本会创建临时自签名证书，用于签署稀疏 MSIX，结束时移除临时私钥。它与桌面更新发布密钥无关。

```powershell
./Build-Jinc.ps1
dotnet run --project tests/DesktopFeedChecks -c Release
```

构建结果为 dist/OnlineRelease/jinc-0.2.6-win-x64.exe。脚本不会上传或安装。编译设置程序时请保留 -p:PublicBuild=true，以使用系统字体。桌面与面板采用独立版本。

## 维护更新源

客户端使用 settings/Jinc.Settings/ReleaseKey.cs 的公钥校验签名，网络更新仅接受相符的 jinc 桌面 x64 安装包。清单是带 payload 和 signature 两个 Base64 字段的 JSON。签名覆盖 payload 原始字节，使用 RSA-PSS 与 SHA-256。载荷含 product、version、size、sha256 和 notes。

维护者在持有匹配的、受 Windows 当前用户保护的密钥的机器上运行 tools/New-DesktopFeed.ps1，指定 -Installer、-KeyFile 和 -Notes。不要提交密钥。独立分支应配置自己的更新地址和公钥。普通用户自行构建不需要发布密钥。

将签名清单 jinc-update.json 和同版安装包一起作为正式 Release 附件或放到同一 NAS 目录。发布前执行以下校验。

```powershell
dotnet run --project tests/DesktopFeedChecks -c Release -- dist/OnlineRelease
```

首次使用旧版桌面时需手动安装带更新功能的版本。若只发布预发行版，客户端使用的 latest 地址可能找不到它。

## 图形资源

仓库已附带自绘图标和台前调度预览图。需要重新生成时，在仓库根目录用 .NET Framework 的 csc.exe 编译 tools/DrawAssets.cs，引用 System.Drawing.dll，运行生成的程序即可。它会重新生成 assets/apps、accounts、drives 和 stage 下的 32 个文件。发布安装包前请对照 third_party/notices 中的各项分发条款。发布清单签名不等同于 Windows Authenticode 文件签名。
