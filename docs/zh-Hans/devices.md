# 设备

[English](../devices.md) · 简体中文

家中的每台设备，包括手机、电视和游戏机：每台设备查询了什么，以及拦截了什么。它是主窗口中的一个部分（#1062）。

它需要一台<strong>家庭服务器</strong>：家中一台一直开着的电脑，运行免费的拦截程序 [AdGuard Home](https://github.com/AdguardTeam/AdGuardHome)。你的路由器让每台设备向它询问每个网站的地址，而它会拒绝列表中的网站。路由器保留自己的软件。NetworkMonitor 读取 AdGuard Home 看到的内容并显示出来。

<strong>设备</strong> 一开始有三个选择：<strong>使用这台 Mac</strong>、<strong>使用 Linux 电脑</strong>，或 <strong>我已经有 AdGuard Home</strong>。

## 在这台 Mac 上设置

任何 Mac 都可以作为家庭服务器，笔记本电脑也可以，只要它在家且未睡眠（#1064、#1082）。它关机、睡眠或被带出门时，使用它的设备将无法打开网站，所以请让笔记本电脑保持打开并接通电源。在笔记本电脑上，<strong>开始设置…</strong> 会提醒这一点。它有三个步骤：

1. <strong>安装 AdGuard Home。</strong>NetworkMonitor 从其开发者处下载它（12 MB），只有与他们发布的文件完全一致时才会安装。由 NetworkMonitor 的辅助程序负责安装，所以 macOS 可能会先要求你打开辅助程序。
2. <strong>先用一台设备试试。</strong>在手机的 Wi-Fi 设置中，将 DNS 设为手动，只填写显示的地址。有设备使用它后，页面会告诉你。家里的其他设备不受影响。
3. <strong>告诉路由器。</strong>在路由器中为这台 Mac 保留地址，记下 DNS 现在的内容，然后换成这台 Mac 的地址。页面中也有改回来的方法。

需要了解的内容：

- <strong>它独立运行</strong>，NetworkMonitor 关闭时也不例外，并随这台 Mac 一起启动，不需要有人登录。它无权访问这台 Mac 的文件或设置。
- <strong>它运行期间，这台 Mac 接通电源时不会自动睡眠。</strong>合上笔记本电脑或选择“睡眠”仍会让它睡眠。
- <strong>它自己的页面只能从这台 Mac 打开</strong>，密码由 NetworkMonitor 生成并保存在钥匙串中。
- <strong>它一开始使用 AdGuard 自己的列表</strong>，并以加密方式将查询发送给 Cloudflare；如果没有应答，则以不加密方式发送。它在这台 Mac 上保留七天的查询记录。
- <strong>NetworkMonitor 自己的设置不会拦住它</strong>：打开 *全部阻止*，或只允许你许可的连接时，它仍会为你家应答。
- <strong>这台 Mac 不在列表中</strong>，除非你也把它自己的 DNS 设为该地址。打开 *加密域名查询* 时，这台 Mac 的查询完全不经过家庭服务器。
- <strong>如果这台 Mac 的地址变了</strong>，页面会说明，并显示旧地址和新地址。
- <strong>它只为网络内部的地址应答</strong>，从不为互联网应答。在别的网络（例如咖啡馆）中，那里的人也可能向它查询：带笔记本电脑出门前请了解这一点。
- <strong>更换路由器后</strong>，请在家中选择 <strong>显示步骤</strong>，然后选择 <strong>使用这个网络</strong>。

齿轮图标中有它的版本、<strong>更新</strong>（当 NetworkMonitor 附带更新的版本时）、<strong>显示步骤</strong>，以及 <strong>从这台 Mac 移除…</strong>，它会移除 AdGuard Home、它的设置和记录。请先将路由器改回原样。卸载 NetworkMonitor 也会移除它；把应用拖到废纸篓则不会，以免你家在毫无提示的情况下无法打开网站。如果更新后的版本无法启动，之前的版本会继续运行。如果 NetworkMonitor 丢失了它的密码，会出现 <strong>重新设置</strong>：它会生成新密码，并保留其他所有内容。

## 在 Linux 电脑上设置

适合一台一直开着的小型电脑，系统为 Ubuntu 或 Debian（#1065）。<strong>开始设置…</strong> 有三个步骤：

1. <strong>在电脑上安装。</strong>在那台电脑上打开终端，粘贴页面显示的命令，并输入电脑的密码。最后它会显示一个由 24 个字母和数字组成的<strong>配对码</strong>。在 NetworkMonitor 中输入它（大小写均可，有没有连字符都行），然后选择 <strong>配对</strong>。
2. <strong>先用一台设备试试</strong>，与在 Mac 上一样，使用那台电脑的地址。
3. <strong>告诉路由器</strong>，并为那台电脑保留这个地址。

这条命令运行的是[一个你可以阅读的脚本](https://github.com/kevinabouhanna/NetworkMonitor/blob/main/Linux/home-server.sh)。它从 AdGuard Home 的开发者处下载，只有与他们发布的文件完全一致时才会安装。

- <strong>电脑上的其他内容保持不变。</strong>AdGuard Home 在电脑的家庭网络地址上应答，电脑自己的查询照旧进行。它使用一个自己的账户运行，无法读取任何人的文件，并随电脑一起启动。如果电脑的防火墙（ufw）已打开，脚本只允许你的家庭网络访问它。
- <strong>配对码就是钥匙。</strong>在你的网络上，任何拥有它的人都可以更改家中拦截的内容。NetworkMonitor 把它保存在这台 Mac 的钥匙串中。
- <strong>Mac 与电脑之间的通信是加密的。</strong>NetworkMonitor 通过配对码识别那台电脑，所以网络上的其他设备无法冒充它。
- <strong>要再次查看配对码，或更新 AdGuard Home</strong>，请再运行一次命令。它的设置和记录都会保留。如果更新后的版本无法启动，之前的版本会继续运行。
- <strong>如果电脑的地址变了</strong>，它会停止应答。请再运行一次命令，在 <strong>设备</strong> 中选择 <strong>输入新的配对码…</strong>，并在路由器中保留这个地址，以免再次发生。
- <strong>更换路由器后</strong>，“设备”可能会说你的家庭服务器在另一个网络上。做法相同：运行命令，然后输入新的配对码。
- <strong>如果电脑上已有程序在做这项工作</strong>，例如 Pi-hole，脚本会说明，并且不做任何更改。
- <strong>它最初的设置与在 Mac 上相同</strong>：使用 AdGuard 自己的列表，将查询发送给 Cloudflare，并在电脑上保留七天的查询记录。

要移除它，请先将路由器改回原样。齿轮图标中有从电脑上移除 AdGuard Home 及其设置和记录的命令；然后选择 <strong>断开连接</strong>。

## 连接到服务器

如果家中已经在运行 AdGuard Home，请在 <strong>设备</strong> 中选择 <strong>连接…</strong> 并输入：

- <strong>地址</strong>：它自己页面的地址，例如 `192.168.1.20:3000` 或 `https://dns.example.com`。
- <strong>用户名</strong> 和 <strong>密码</strong>：登录该页面时使用的用户名和密码。

然后点按 <strong>连接</strong>。macOS 可能会询问是否允许 NetworkMonitor 查找本地网络上的设备：请允许，否则无法连接到服务器。只有“设备”需要这项权限。

- <strong>密码保存在这台 Mac 的钥匙串中</strong>，不保存在其他任何地方。
- <strong>没有 https 时，密码会不加密地经过你的家庭网络</strong>，就像浏览器访问该页面时一样。所以，只有当地址在家中时（例如 192.168.1.20 这样的私有地址，或以 `.local` 结尾的名称），NetworkMonitor 才接受不带 `https://` 的地址，并且只在你连接它时所在的网络上询问它。在咖啡馆里，它什么都不会询问。
- <strong>macOS 不信任的证书会被拒绝</strong>（用配对码配对的电脑则通过配对码识别），被转到另一个地址时也一样。

## 读懂窗口

- <strong>顶部</strong> 是今天拦截了多少次查询、一共有多少次，以及来自多少台设备。
- <strong>左侧</strong> 是今天查询过的每台设备，拦截最多的在最前面。每台设备都有[名称](#名称)。当服务器是这台 Mac 时，它上面的虚拟机合并为一行：<strong>这台 Mac 上的虚拟机</strong>（#1085）。
- <strong>右侧</strong> 是所选设备的一天：每小时一个柱形，然后是它查询过的每个网站、查询了多少次，最近一次是 <strong>已打开</strong> 还是 <strong>已阻止</strong>，以及一个用来更改的按钮。
- <strong>键盘</strong>：用 Tab 键移到列表上（整个列表只占一个停留位置），然后使用 ↑ 和 ↓。

页面显示时，它每 10 秒读取一次服务器，其他时候完全不读取。

## 名称

每台设备都会自动获得一个名称（#1089），取以下各项中最先有的一项：

1. 你用 <strong>重新命名…</strong> 为它取的名称。
2. AdGuard Home 中的名称，通常来自路由器。
3. 它对自己的称呼。NetworkMonitor 会询问列表中的每台设备，就像 Mac 之间通过 Bonjour 互相询问一样。手机、电脑、音箱和许多电视都会回答。
4. 一个推测：根据只有某一类设备才会查询的内容（*PlayStation*），或根据制造商（*Xiaomi 设备*）。名称是推测时，页面会说明。

完全不了解的设备以地址显示，直到你选择 <strong>命名…</strong>。

- <strong>macOS 可能会询问</strong> 是否允许 NetworkMonitor 查找本地网络上的设备。如果不允许，就无法询问设备的名称。
- <strong>它只在家中询问</strong>，也就是服务器所在的网络，并且只在页面显示时询问。
- <strong>制造商</strong> 只有在 NetworkMonitor 的辅助程序已打开时才能得知，例如这台 Mac 就是服务器时。大多数手机会隐藏硬件地址，所以无法得知它们的制造商。
- <strong>休眠的设备会保留名称。</strong> 找到的名称保存在这台 Mac 上，断开服务器连接后就会被忘记。

## 阻止和允许

网站旁边的 <strong>阻止</strong> 或 <strong>允许</strong> 会询问在哪里（#1063）：<strong>在</strong>你正在查看的设备上，或 <strong>在所有设备上</strong>。它对这个网站及其下的所有地址都有效，之后名称下方会说明这是你的选择，以及在哪里有效。

- <strong>它会先询问服务器更改是否生效</strong>，然后才告诉你。如果另一条规则优先级更高，或者它的过滤功能已关闭，页面会说明这一点，并恢复原样。早于 0.107.58 的 AdGuard Home 无法回答关于某台设备的询问，所以在那里会直接进行更改。
- <strong>设备可能在几分钟内仍能打开某个网站</strong>：它记住了上一次的答案。
- <strong>设备自己的选择优先于所有设备的选择</strong>；如果允许了某个网站或范围更大的网站（`example.com` 之于 `www.example.com`），无论还阻止了什么，它都能打开。选择 <strong>在所有设备上</strong> 会替换每台设备上对这个网站的选择。
- <strong>阻止服务…</strong> 以同样的方式完整阻止 YouTube、Roblox 或 AdGuard Home 认识的任何服务。服务器把设备的服务与它的名称保存在一起，所以没有名称的设备会以它目前显示的名称命名。有自己的服务列表的设备，不再跟随你在 AdGuard Home 中为整个家所做的更改；你在这里为所有设备所做的选择仍对它有效。
- <strong>暂停 10 分钟</strong> 会停止家中的所有拦截。时间由服务器自己计算，所以即使这台 Mac 关机，拦截也会恢复。<strong>恢复阻止</strong> 可以提前结束暂停。
- <strong>重新命名…</strong> 为设备换一个名称，保存在服务器上。名称跟随设备的地址，所以如果路由器把这个地址分给了别的设备，名称也会跟着过去；你可以在 AdGuard Home 的 *设置 › 客户端设置* 中改用设备的 MAC 地址。

在 AdGuard Home 中，这些网站位于 *过滤器 › 自定义过滤规则*，在写有 NetworkMonitor 名称的两行之间。它只写入那里：其他规则都保持原样。断开连接后，它们仍会保留。

## 它无法分辨的内容

- <strong>查询不是流量。</strong> 设备在打开网站之前会先查询它，然后在一段时间内记住答案。次数说明它询问了多少次，而不是下载了多少，所以从不以 MB 显示。
- <strong>有些查询会绕过它。</strong> 使用自己的加密 DNS、VPN 或 iCloud 专用代理的设备不会询问家庭服务器，所以在这里显示得较少，或者什么都不显示。
- <strong>只有服务器记录下来的内容。</strong> 如果 AdGuard Home 的查询日志已关闭，就没有内容可显示，页面会说明这一点。非常繁忙的家庭，一天最多读取最近的 60,000 次查询，页面会说明从什么时候开始统计。

## 服务器停止时

如果家庭服务器关闭了，使用它的设备可能无法打开网站。连续两次没有应答后，页面会说明它从什么时候开始没有应答，<strong>不使用它…</strong> 中有把路由器改回去的步骤。当天已经读取的内容仍显示在下方。只有在 <strong>设备</strong> 打开时才会显示这些：没有通知。

## 断开连接

对于你自己连接的服务器，齿轮图标中有服务器的地址、用户名和版本，以及 <strong>断开连接</strong>，它会忘记服务器，并从钥匙串中删除密码。服务器本身不会改变：它会继续为你的家拦截。
