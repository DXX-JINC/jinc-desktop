# jinc 桌面 0.2.0

Windows x64 桌面工具，包含 Dock、菜单栏、控制中心、台前调度、文件堆栈和桌面小组件。由 [JINC](https://github.com/DXX-JINC) 维护。此项目基于拾壹0x7f 的 [Vitro Desktop](https://github.com/shiyi-0x7f/vitro-desktop/commit/323300a5cb17310794d2c67fb9a09a7b8f1f19ce) 独立开发。

## 首次运行

首次导入 Windows 任务栏时会合并重复的快捷方式，保留不同启动参数。默认不为 Dock 额外缩小桌面可用区域，最大化窗口可能位于 Dock 下方。远程控制兼容默认开启，录屏和远程协助可看到 jinc 界面，玻璃效果会使用壁纸。可在设置的系统页面关闭。已保存的开关值优先。

## 安装与更新

在 [Releases](https://github.com/DXX-JINC/jinc-desktop/releases) 中查找正式版的 `jinc-0.2.0-win-x64.exe`。若尚无正式版，可参考[构建说明](BUILD.md)。安装包支持新装和覆盖升级。升级前备份个人数据，确认原数据盘可以访问，手动回装旧版本时注意配置兼容性。

打开 **设置 → 关于 → 桌面更新源**。选择来源后点击“保存更新源”。默认仅检查本地目录。

- **本地**　将可信的 `jinc-版本-win-x64.exe` 放进数据目录下的 Updates。本地模式只检查名称和产品版本，不验证网络清单签名。
- **GitHub**　检查最新正式版附带的签名清单。下载和安装前会询问。
- **NAS**　填写受信任的 HTTPS 目录或 Windows 共享目录。目录内放置同一版本的安装包与 `jinc-update.json`。不要在地址中填写凭据。

打开自动检查后，启动设置时会检查已保存的来源。只有更高版本会提示更新。同版本修复请直接运行安装包。

## 随附组件

安装前可在个人数据位置页面查看 Windows App SDK 和 Windows SDK 的许可条款，安装后可在 Documents/ThirdPartyNotices 中查看。微软运行组件适用其各自条款。公开版采用系统字体和自绘分类图标，应用名称仅用于标识兼容的软件。绘制程序见 [DrawAssets.cs](tools/DrawAssets.cs)。

## 插件与音乐

桌面、[插件面板](https://github.com/DXX-JINC/jinc-plugin-panel)和[插件市场](https://github.com/DXX-JINC/jinc-plugins)分别维护。本版内置面板 0.2.4。插件建议可在[许愿墙](https://github.com/DXX-JINC/jinc-plugins/issues)提出。AirFlash 仍在实验阶段，本安装包未集成 AirPlay 投送。

“正在播放”支持 1×1、2×1、2×2。播放器需提供 Windows 媒体会话。可将有权使用的 UTF-8 歌词文件放入个人资料目录的 Lyrics 文件夹，按“歌手 - 歌名.lrc”命名。

## 反馈与隐私

[提交问题](https://github.com/DXX-JINC/jinc-desktop/issues)时请附 Windows 版本、显示缩放和复现步骤。不要上传个人资料、登录凭据、完整日志、账户库或转储文件。请阅读[隐私说明](tools/installer/privacy-policy.txt)。

## 感谢与许可

感谢拾壹0x7f 及 [Vitro Desktop](https://github.com/shiyi-0x7f/vitro-desktop) 的贡献者，感谢 wynter-yaxley 及 [Atrium Desktop](https://github.com/wynter-yaxley/atrium-desktop) 团队。感谢 s0ng1v 及 [Octans](https://github.com/s0ng1v/Octans) 的贡献者为电量插件提供基础，也感谢 Ding-Kyoma 及 [AirFlash](https://github.com/Ding-Kyoma/AirFlash) 团队为投送实验提供参考。感谢所有上游作者、依赖维护者和测试用户。

保留 Copyright (c) 2026 拾壹0x7f (shiyi-0x7f)。本衍生项目按 [GNU AGPL-3.0-only](LICENSE) 提供。详见[上游致谢](ACKNOWLEDGMENTS.md)、[第三方声明](third_party/notices)和[修改记录](CHANGELOG.md)。第三方素材和商标受各自条款约束。
