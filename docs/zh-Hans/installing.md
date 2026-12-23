# 安装、更新和卸载

[English](../installing.md) · 简体中文

NetworkMonitor 可在 macOS 13 或更高版本上运行，支持 Apple 芯片和 Intel 芯片的 Mac。它以一个通用磁盘映像 `NetworkMonitor.dmg` 提供，附在每个 [GitHub 发布版本](https://github.com/kevinabouhanna/NetworkMonitor/releases)中。

## 已签名并经过公证

NetworkMonitor 使用 Kevin Abou Hanna 的 Apple <strong>Developer ID</strong>（团队 `GRQKG7M8CL`）签名，并经过<strong>公证</strong>：Apple 已检查过它是否含有恶意软件，并签发了随应用一起提供的票据。因此 macOS 知道它的开发者是谁，打开它时不会显示警告。1.13 及更早版本没有经过签名和公证，需要你在“系统设置”中点按 <strong>仍要打开</strong> 来批准。

如果你不想直接信任一个二进制文件，全部代码都在这个仓库中，而且[自己构建](../development.md)（英文）只需要 Apple 免费的 Command Line Tools。

## 安装

1. [下载 NetworkMonitor.dmg](https://github.com/kevinabouhanna/NetworkMonitor/releases/latest/download/NetworkMonitor.dmg)，打开它，然后将 <strong>NetworkMonitor</strong> 拖到 <strong>应用程序</strong> 文件夹中。
2. 从“应用程序”文件夹中打开 NetworkMonitor。

也可以用 [Homebrew](https://brew.sh) 从 NetworkMonitor 自己的 [tap](https://github.com/kevinabouhanna/homebrew-tap) 安装：

```sh
brew install --cask kevinabouhanna/tap/networkmonitor
```

菜单栏中会出现 ↓ ↑ 读数。在你打开它的窗口之前，NetworkMonitor 没有程序坞图标；一切都从这个读数开始。如果想让它改为显示在程序坞中，或两者都显示，可以在 <strong>设置 › 外观</strong> 中点按程序坞，再在 <strong>NetworkMonitor 显示在</strong> 中选择。它会把自己设为登录时启动，你可以在 <strong>设置</strong> 中关闭。

第一次打开时，欢迎窗口会分四步完成设置，每一步都有 <strong>返回</strong> 和 <strong>下一个</strong>（#940、#974）。各步上方有你的菜单栏和程序坞的预览，会随你的选择而变化：

1. <strong>你想看到什么？</strong> 在实时网速、已用流量和广告拦截中任选几项：选中的项会显示一个对勾，你点按时，窗口后面的菜单栏也会随之变化。选中的每一项在菜单栏中都有自己的位置；程序坞显示其中的第一项。一项都没选时，只显示实时网速。<strong>跳过设置</strong> 保持现状，直接进入权限。
2. <strong>它应该显示在哪里？</strong> 菜单栏、程序坞或两者，每一项都有一个小预览，显示它会是什么样子。选择程序坞或两者时，程序坞图标显示你的第一项。
3. <strong>按你的喜好设置</strong>：<strong>网速颜色</strong>（菜单栏自身的颜色，或一组配色）、实时网速显示什么、程序坞图标显示什么，以及弹出窗口有哪些视图，每一项只在相应位置显示时出现（#974）。
4. <strong>几项权限</strong>，见下文，只在还有权限没打开时显示。

最后一步有 <strong>完成后带我看看设置</strong>，默认打开：点按“完成”后会打开 <strong>设置 › 外观</strong> 及其导览。

之后这一切都在 <strong>设置 › 外观</strong> 中。权限这一步会列出 NetworkMonitor 在你同意后能做的每一件事，都不是必需的（#134、#870）：

- <strong>查看你的应用访问了哪些网站</strong>：一个内容过滤器，用于在[连接](connections.md#网站名称)中显示服务器的名称，并让阻止功能成为可能。
- <strong>按名称识别你的 Wi-Fi 网络</strong>：只有在获得定位服务权限后，macOS 才会提供网络名称，而它只用于这一个用途。没有这项权限时，网络会显示为类似 *Wi-Fi · 3f2a* 的名称。
- <strong>登录时启动</strong>：一个开关，默认打开，这样重新启动后也会继续计数。
- <strong>总量中不含你自己网络中的流量</strong>：后台辅助程序，只在能运行它的副本中提供。使用热点时，它还会暂停 macOS 自己的更新。<strong>允许辅助程序…</strong> 会打开“系统设置”，你在那里打开它一次即可。
- <strong>自动安装更新</strong>：新版本会自动安装（见[下文](#更新)）。关闭时，每个新版本都会提示你（#710）。

只有当你用 <strong>完成</strong> 或关闭按钮关闭它时，它才会被标记为已看过：如果在它打开时退出，下次还会出现。这几项都不会再主动询问。你跳过的项目会保留在 <strong>设置 › 通用</strong> 的 <strong>完成设置</strong> 中，那里列出仍未打开的项目，全部打开后就会消失；网站名称在“连接”的设置中也有 <strong>打开…</strong>，辅助程序在“网络”页面中。

如果你打开的功能需要其中某项权限，在它能正常工作之前，你使用它的地方会说明这一点（#868）：一条橙色提示，说明哪些事没有发生，并附上解决问题的那个按钮。广告拦截、全部阻止和“连接”中你的规则会在内容过滤器未运行时提示，并提供 <strong>打开…</strong>；macOS 在“系统设置”中等待你操作时，则提供 <strong>打开系统设置</strong>。如果后台辅助程序未获允许，macOS 自己的更新就不会暂停，热点模式会在菜单栏的 <strong>在此网络上节省流量</strong> 下方提示，并提供 <strong>允许辅助程序…</strong>。如果“定位服务”未获允许，“流量历史”会提示 Wi-Fi 网络显示为代码；这一条只是建议，所以点按它的 ✕ 就会永久关闭。

在 macOS 询问的地方，相应的行和提示会说明发生了什么（#869）：

- <strong>不允许</strong>：显示 *macOS 未获准打开它。请重试，并选择“允许”。*，并提供 <strong>重试</strong>；网站名称和 <strong>加密域名查询</strong> 都是如此。
- <strong>正在等待你在“系统设置”中操作</strong>：步骤会保留，并提供 <strong>打开系统设置</strong> 和 <strong>取消</strong>。点按“取消”会停止等待，在你再次打开之前，它会保持关闭。
- 因为其他原因<strong>没有打开</strong>：macOS 给出的原因会显示在该行下方。

## 更新

从 1.15 开始，NetworkMonitor 使用 Sparkle 自行更新（#132）。<strong>设置 › 更新</strong>（#710）会显示你的版本和上次检查新版本的时间，开关下方有一句话，说明按照当前的开关会发生什么。

<strong>自动检查更新</strong> 默认打开，每天向 GitHub 询问一次是否有新版本（使用热点时不会询问），并提示你：显示新功能，准备好后点按 <strong>安装更新</strong> 即可。如果发现新版本时主窗口是打开的，它会以卡片的形式出现在边栏的 <strong>设置</strong> 上方，也会出现在“设置”中：<strong>安装并重新启动</strong> 会下载新版本并重新启动到新版本，<strong>新功能</strong> 显示更新说明，点按卡片上的 ✕ 则会收起卡片，等到第二天检查时再提醒。<strong>立即检查</strong>，或菜单中的 <strong>检查更新…</strong>，会立即检查。

<strong>自动安装更新</strong>（#710）默认关闭，打开后，新版本会自动安装。它在后台下载，并在 NetworkMonitor 的窗口都已关闭、没有进行网速测试时安装；NetworkMonitor 会重新启动，需要几秒钟。如果窗口是打开的，会有一张卡片告诉你更新已就绪：关闭窗口后它就会安装，也可以选择 <strong>立即重新启动</strong>。下次打开窗口时，会有一张卡片告诉你安装了哪个版本。它需要每日检查，所以关闭每日检查时，这个开关不可用。更新窗口中自动下载并安装更新的选项，与它是同一个选择。

重新启动到新版本后，你之前打开的窗口会重新打开。只有当更新的磁盘映像使用应用内置的密钥签名时，才会安装它。

“设置”中的 <strong>获取测试版</strong>（#585）默认关闭，打开后，新版本会先于其他人送到你这里，让你提前试用新功能。测试版可能有问题：开关下方的 <strong>报告测试版的问题</strong> 会在 GitHub 上新建一个问题。关闭后，你会保留当前的测试版，直到下一个版本发布，之后照常更新。如果同时打开 <strong>自动安装更新</strong>，测试版也会自动安装。

1.15 之前的版本，或者想手动更新时：

1. 下载新的 `NetworkMonitor.dmg`。
2. 将 NetworkMonitor 拖到“应用程序”文件夹中，然后选择 <strong>替换</strong>。
3. 打开它。

从 1.13 或更早版本更新时，macOS 会再询问一次定位服务权限：应用现在使用 Developer ID 签名，而不是它自己的证书，所以 macOS 这一次会把它当作新应用。

你的设置、总计和流量历史都保存在应用之外，不会受影响。

如果你使用[热点模式](hotspot-mode.md)，它的辅助程序会随新版本一起更新，不会询问任何问题。如果你之前使用的版本中辅助程序要求输入密码，NetworkMonitor 会提示一次新的辅助程序：在“系统设置”中打开它后，旧辅助程序的 sudoers 规则就会被移除。

用 Homebrew 安装的版本也会这样自己更新；除非你加上 `--greedy`，`brew upgrade` 不会更新它。每个新版本发布后一天之内，cask 就会跟上。

如果从源代码检出构建，`make update` 会拉取代码、运行测试、重新构建并重新安装。测试会先运行，所以有问题的拉取不会替换掉正常工作的版本。

## 卸载

右键点按菜单栏读数，然后选择 <strong>卸载 NetworkMonitor…</strong>，或在“设置”底部点按它。它会依次：

1. 移除内容过滤器（如果你打开了网站名称）：它的设置，以及 <strong>加密域名查询</strong> 和 <strong>增强型广告拦截</strong> 的设置（#871），会立即移除，扩展本身由 macOS 移除，可能要到下次重新启动时才完成；
2. 移除辅助程序（如果已安装），辅助程序会先恢复它更改过的内容（没有 Developer ID 的构建版本中的辅助程序会要求输入密码）。如果这一步失败或你取消了，其他内容都不会被改动；
3. 恢复热点模式在没有辅助程序的情况下更改过的设置；
4. 移除登录项、你的流量历史和你的设置；
5. 将应用移到废纸篓。

<strong>直接把应用拖到废纸篓是不一样的。</strong>辅助程序会在一小时内发现应用已经不在了，然后恢复它所做的更改（系统更新设置、受管理的策略、低数据模式），并移除自己。但那些不需要密码就能更改的更新设置会一直保持关闭，因为记录如何撤销这些更改的是应用本身，而它已经不在运行，没有东西能读取这些记录。如果你已经把它拖到了废纸篓，请把它拖回来，打开它，再从菜单中卸载。

如果你是用 Homebrew 安装的，请先从菜单中卸载，再运行 `brew uninstall --cask networkmonitor`，它只会移除剩下的部分。

如果从源代码检出构建，`Scripts/uninstall.sh` 会做同样的事。

## macOS 如何显示辅助程序

如果你打开热点模式，或在“网络”页面上选择 <strong>允许辅助程序…</strong>（#848），应用会注册一个小型辅助程序，macOS 会在 <strong>系统设置 › 通用 › 登录项与扩展</strong> 的 <strong>允许在后台</strong> 下、NetworkMonitor 名下列出它，等你打开（#131）。它每小时运行的自我修复任务也列在 NetworkMonitor 名下。它具体能做什么，请参阅[热点模式](hotspot-mode.md#辅助程序)。
