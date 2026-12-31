# jinc 桌面 0.2.6

Windows x64 桌面工具，包含 Dock、菜单栏、控制中心、台前调度、文件堆栈和桌面小组件。由 [JINC](https://github.com/DXX-JINC) 维护。此项目基于拾壹0x7f 的 [Vitro Desktop](https://github.com/shiyi-0x7f/vitro-desktop/commit/323300a5cb17310794d2c67fb9a09a7b8f1f19ce) 独立开发。

**[下载 Windows x64 安装包](https://github.com/DXX-JINC/jinc-desktop/releases/download/v0.2.6/jinc-0.2.6-win-x64.exe)** · [更新记录](CHANGELOG.md) · [插件市场](https://github.com/DXX-JINC/jinc-plugins/) · [反馈问题](https://github.com/DXX-JINC/jinc-desktop/issues)

## 0.2.6 有什么变化

- 在设置 → 插件 → 本地二进制插件中手动安装 .jincbin 设置页扩展和常驻组件。原有社区文字卡片仍从原入口导入，保留按显示位置授权的方式。
- 增加作者公钥指纹与信任级别提示。作者签名只能验证来源和完整性。未签名二进制包仅允许在开发者模式下手动安装，每次安装或更新都要确认。此模式默认关闭。
- 常驻组件可在运行中更新和卸载。宿主负责停止进程树，更新自检失败时恢复旧版本及启用状态。
- 修复更换安装目录后 Windows 通知身份冲突。遇到 0x80073D0B 时最多重试一次，失败保留日志，不阻塞主程序安装。

首次使用请下载上面的 EXE。使用旧版可覆盖升级，开发者可在 [0.2.6 发布页](https://github.com/DXX-JINC/jinc-desktop/releases/tag/v0.2.6) 下载 `jinc-0.2.6-source.zip`，其中包含卡片 SDK、示例和打包助手源码。

## 首次运行

首次导入 Windows 任务栏时会合并重复的快捷方式，保留不同启动参数。默认不为 Dock 额外缩小桌面可用区域，最大化窗口可能位于 Dock 下方。远程控制兼容默认开启，录屏和远程协助可看到 jinc 界面，玻璃效果会使用壁纸。可在设置的系统页面关闭。已保存的开关值优先。

## 安装与更新

安装程序会尝试配置实时通知。Windows 提示授权时，仅在信任安装包来源的情况下允许。注册通知身份包时临时信任本机证书，完成后移除临时信任。通知访问由 Windows 单独控制。

在 [Releases](https://github.com/DXX-JINC/jinc-desktop/releases) 中查找正式版的 `jinc-0.2.6-win-x64.exe`。自行编译请参考[构建说明](BUILD.md)。安装包支持新装和覆盖升级。升级前备份个人数据，确认原数据盘可以访问，手动回装旧版本时注意配置兼容性。

全新安装优先使用 `D:\jinc桌面`。选择其他安装根目录时，程序位于其下的 Program，个人数据默认位于同级的 JincData，也可以单独选择数据位置。D 盘不符合要求时，会尝试其他非系统固定盘，再回退到本地应用数据目录下的 Programs。请使用可写的 NTFS 或 ReFS 目录。已有安装沿用原程序位置，保留原数据位置时无需手动复制。请勿删除包含个人数据的整个安装根目录。

打开 **设置 → 关于 → 桌面更新源**。选择来源后点击“保存更新源”。首次使用默认选择 GitHub，已保存的来源优先。

- **本地**　将可信的 `jinc-版本-win-x64.exe` 放进数据目录下的 Updates。本地模式只检查名称和产品版本，不验证网络清单签名。
- **GitHub**　检查最新正式版附带的签名清单。下载和安装前会询问。
- **NAS**　填写受信任的 HTTPS 目录或 Windows 共享目录。目录内放置同一版本的安装包与 `jinc-update.json`。不要在地址中填写凭据。

打开自动检查后，启动设置时会检查已保存的来源。只有更高版本会提示更新。同版本修复请直接运行安装包。

## 可选备用线路

桌面选择 GitHub 后可保存两个 HTTPS 备用目录。将正式版的 jinc-update.json 和对应安装程序按原文件名放在同一个目录。仅使用可信站点。主源较慢时并行检查小清单，安装程序逐条线路下载。线路会看到 IP 和请求文件名。桌面更新签名和哈希校验保持启用。NAS 和本地模式不访问这些备用地址。

插件的线路在插件页面独立配置，镜像应包含 catalog.json 和原名插件包。缓存仅供断网时浏览。没有配置备用地址时只用原来的线路。

## 随附组件

安装前可在个人数据位置页面查看 Windows App SDK 和 Windows SDK 的许可条款，安装后可在 Documents/ThirdPartyNotices 中查看。微软运行组件适用其各自条款。公开版采用系统字体和自绘分类图标，应用名称仅用于标识兼容的软件。绘制程序见 [DrawAssets.cs](tools/DrawAssets.cs)。

## 插件与音乐

桌面、[插件面板](https://github.com/DXX-JINC/jinc-plugin-panel)和[插件市场](https://github.com/DXX-JINC/jinc-plugins)分别维护。本版内置面板 0.2.6。插件建议可在[许愿墙](https://github.com/DXX-JINC/jinc-plugins/issues)提出。AirFlash 仍在实验阶段，本安装包未集成 AirPlay 投送。

“正在播放”支持 1×1、2×1、2×2。播放器需提供 Windows 媒体会话。可将有权使用的 UTF-8 歌词文件放入个人资料目录的 Lyrics 文件夹，按“歌手 - 歌名.lrc”命名。

## 使用社区卡片

1. 打开 **设置 → 插件 → 安装本地插件**，选择社区卡片的 `.jincplugin` 文件。
2. 核对作者、内容和展示位置。只勾选希望展示的位置，再确认安装。选择桌面便笺后，在一张便笺中输入 `@jinc`。
3. 在“已安装”中可撤销单个位置的授权、停用或删除卡片。若保留了上一版，可回退并重新授权。
4. 点击“检查社区更新”获取已审核的目录，再自行确认安装。离线时可选择“导入离线审核目录”。

卡片 API 1 只支持文字展示，不执行第三方 DLL 或 EXE。未签名卡片无法核实作者。开发者可以自行分发卡片，进入社区市场须经维护者审核。

## 反馈与隐私

[提交问题](https://github.com/DXX-JINC/jinc-desktop/issues)时请附 Windows 版本、显示缩放和复现步骤。不要上传个人资料、登录凭据、完整日志、账户库或转储文件。请阅读[隐私说明](tools/installer/privacy-policy.txt)。

## 感谢与许可

感谢拾壹0x7f 及 [Vitro Desktop](https://github.com/shiyi-0x7f/vitro-desktop) 的贡献者，感谢 wynter-yaxley 及 [Atrium Desktop](https://github.com/wynter-yaxley/atrium-desktop) 团队。感谢 s0ng1v 及 [Octans](https://github.com/s0ng1v/Octans) 的贡献者为电量插件提供基础，也感谢 Ding-Kyoma 及 [AirFlash](https://github.com/Ding-Kyoma/AirFlash) 团队为投送实验提供参考。感谢所有上游作者、依赖维护者和测试用户。

保留 Copyright (c) 2026 拾壹0x7f (shiyi-0x7f)。本衍生项目按 [GNU AGPL-3.0-only](LICENSE) 提供。详见[上游致谢](ACKNOWLEDGMENTS.md)、[第三方声明](third_party/notices)和[修改记录](CHANGELOG.md)。第三方素材和商标受各自条款约束。

## 卸载与个人数据

在 Windows「已安装的应用」中卸载 jinc桌面。默认保留数据。选择删除时请检查窗口中的实际路径和文件列表，再确认永久删除。目录中与 jinc 文件同名的个人文件也可能被列出，如有疑问请选择保留并先备份。静默卸载保留数据。旧卸载器无法识别交互状态时也会保留数据。

清理只针对当前数据位置，按已知相对路径筛选，检查目录标记、链接和文件变化。未识别文件、旧位置的副本、用户桌面上的实际文件及外部目录均不作为清理目标。清理遇到异常可能留下部分文件，勿直接删除整个上级目录。


## 本地二进制插件
[本地二进制扩展与信任规则](BINARY-API.md)。示例和开发工具命令适用于完整源码工作区。官方市场仍仅接受 JINC 签名。
