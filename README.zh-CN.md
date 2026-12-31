<p align="center">
  <img src="assets/icon.png" width="128" height="128" alt="WayLook 图标">
</p>

<h1 align="center">WayLook</h1>

<h3 align="center">你的 AI，正在偷偷做你没要的功能。</h3>

<p align="center">
  WayLook 威路客把整个软件画成一张活地图：AI 改到哪，哪里亮；一跑偏，就变红。<br>
  不懂代码，也一眼看穿。<br>
  配合 Claude Code 和 Codex 使用的开源 Mac 应用。
</p>

<p align="center">
  <a href="https://waylook-media.wayjet.io/intro-zh-h264.34b6e978.mp4"><img src="https://img.shields.io/badge/看介绍视频-1%3A28-E5484D?style=for-the-badge" alt="看 1 分 28 秒介绍视频"></a>
  <a href="#start"><img src="https://img.shields.io/badge/怎么开始用-2F81F7?style=for-the-badge" alt="怎么开始用"></a>
  <a href="https://waylook.wayjet.io"><img src="https://img.shields.io/badge/官网-24292F?style=for-the-badge" alt="官网"></a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/配合-Claude_Code_和_Codex-8250DF" alt="配合 Claude Code 和 Codex">
  <img src="https://img.shields.io/badge/编译要-macOS_15.6%2B-black" alt="编译要 macOS 15.6 或更新">
  <img src="https://img.shields.io/badge/Swift-SwiftUI-F05138" alt="Swift 和 SwiftUI">
  <img src="https://img.shields.io/badge/使用数据-不上传-2EA44F" alt="不上传使用数据">
  <img src="https://img.shields.io/badge/license-MIT-blue" alt="协议 MIT">
</p>

<p align="center">
  <a href="README.md">English</a> · <b>简体中文</b>
</p>

![工作看板：上面是做完几件、今天用掉多少额度、谁在干活；下面是软件的结构图，计划外的积分系统标成红色](https://waylook.wayjet.io/assets/board.webp)

<sub>工作看板：上面是做完几件、今天用掉多少额度、谁在干活；下面是软件的结构图，计划外的积分系统标成红色。图里的功能和数字只是举例，WayLook 画的是你自己的软件。</sub>

<table>
  <tr>
    <td width="50%" valign="top">
      <a href="#what"><img src="https://waylook-media.wayjet.io/loop-map-zh.428f37db.webp" alt="动图：AI 在改的几块在结构图上亮起来"></a><br>
      <b><a href="#what">AI 在改什么？</a></b><br>
      它改到软件的哪一块，结构图上哪一块就亮。
    </td>
    <td width="50%" valign="top">
      <a href="#progress"><img src="https://waylook.wayjet.io/assets/plan.webp" alt="这一版的清单，新想法放在下面的停车场"></a><br>
      <b><a href="#progress">做到哪了？</a></b><br>
      这一版清单上的每件事，都写明了做到什么算完。
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a href="#drift"><img src="https://waylook-media.wayjet.io/loop-drift-zh.e1bedf83.webp" alt="动图：清单上没有的东西一做就变红"></a><br>
      <b><a href="#drift">有没有跑偏？</a></b><br>
      AI 的任务卡上一出现清单外的活，马上标红。
    </td>
    <td width="50%" valign="top">
      <a href="#cost"><img src="https://waylook.wayjet.io/assets/cost.webp" alt="本周的 token 用量，按天、按项目分开"></a><br>
      <b><a href="#cost">额度花了多少？</a></b><br>
      Claude Code 和 Codex 按天、按项目记 token；Claude、Codex、Grok 的额度各用了多少。
    </td>
  </tr>
</table>

<sub>两张动图是同一个例子：这一轮在做搜索，报表不在这一版的清单上。清单和用量两张图是另一个例子。图里的功能和数字只是举例。</sub>

## 不停点「同意」，做出一堆用不上的功能

**AI 问得太专业，看不懂，只好都同意**

AI 写软件越来越强，可大多数人看不见它在改什么，看不懂它写的，也管不住它往哪走。它还常按自己的理解，问你要不要顺手把别的也做了。问题又短又专业，怕说错，只好点「同意」。每同意一次，要做的东西就多一件。

![动图：原计划 3 天做 5 个功能，5 个都能用；一路点「同意」，19 天做了 63 个功能，只有 1 个能用](https://waylook-media.wayjet.io/loop-problem-zh.40df2d3e.webp)

<sub>原计划 3 天做 5 个功能。一路点「同意」，19 天做了 63 个，能用的只有 1 个。这是演示用的例子，不是统计数据。</sub>

这时候你真正想知道的，只有四件事：

1. [AI 在改什么？](#what)
2. [做到哪了？](#progress)
3. [有没有跑偏？](#drift)
4. [额度花了多少？](#cost)

WayLook 把这四件事摆到一屏上。不用看代码，也知道该不该管。

<a id="what"></a>

## 软件结构图上，AI 正在改哪一块，哪一块就亮

**同时开几个 AI，也分得清谁在干活、谁在等你**

WayLook 读你电脑上的代码，把整个软件画成一张图，就是本页最上面那张。AI 正在改哪一块，哪一块就亮绿灯；它的任务卡上写着计划外的事，那一块就变红。点任意一块，看它是做什么的、跟谁相连。

![动图：结构图上，Claude Code 在改的搜索页、搜索服务、搜索目录亮着，连线上有光点流动](https://waylook-media.wayjet.io/loop-map-zh.428f37db.webp)

<sub>Claude Code 在改搜索，结构图上搜索页、搜索服务、搜索目录跟着亮起来。图里的功能只是举例。</sub>

每个项目的「系统结构」页上，「诊断」一栏开头是四行：这个项目的严重问题、它在 GitHub 上的自动检查结果、没提交的改动，以及离项目标准还差多少（每处差距带一条改法）。严重问题来自你在项目里自己维护的一张表 `docs/incidents/active-p1-queue.md`。每个问题的编号和状态怎么写，见 [plan/version](plan/version) 文件夹里中文那份版本计划规则的第 5 节；「诊断」还会显示每个问题的标题和日期：标题取自表头含「标题」「问题」或 `title` 的那一栏；日期取表头含「发现」或 `detected` 那一栏里第一个写成 YYYY-MM-DD 的日期，那里没有，就从编号那一格里找。

正在干活的 Claude Code 和 Codex 对话都列在一起：在哪个项目、做到哪一步、改了几个文件。哪个停下来等你回话，WayLook 会提醒你，不让它白等。打开开关（菜单栏列表里的齿轮，或者「设置」）以后，等你超过 15 分钟还会发一条 macOS 通知。

![动图：点开 Mac 菜单栏里的 WayLook，两个正在进行的会话：Claude Code 正在改搜索，Codex 在等你回话](https://waylook-media.wayjet.io/loop-menu-zh.4402d2b6.webp)

<sub>点开菜单栏就看到：Claude Code 正在改搜索，第 2 步，计划内；Codex 在等你回话：「这次要做报表吗？」这个例子里，报表不在这一版的清单上。图里的功能只是举例。</sub>

<a id="progress"></a>

## 开工前，先说好做到哪算完

**不定终点，AI 能一直做下去**

告诉 AI 你想做什么，由它列出这一版的清单：最多 7 件事，每件都写清楚要做什么、怎样算做完。你看过、点了头，清单就定下来，AI 自己多做的都算跑偏。半路冒出来的新想法不会丢，先放进「停车场」，等这一版做完再挑。

![这一版的清单有五件事，计划外的新想法放在下面的停车场](https://waylook.wayjet.io/assets/plan.webp)

<sub>这一版的清单有五件事，计划外的新想法放在下面的停车场。图里的功能和数字只是举例。</sub>

**AI 说做完了，你试过才算完。** 「做完了」只是它自己说的。每件事怎样算做完，开工前就写在清单里。不用看代码，照着试一遍：对，就算它做完；不对，就让 AI 接着改。[官网](https://waylook.wayjet.io)上有一段互动演示，可以动手试一次。

<a id="drift"></a>

## AI 一跑偏，你就能看见

**AI 开发时，往往会自己偷偷改变方向**

你让它做搜索，它做着做着，可能就去做清单上没有的东西了。WayLook 拿 AI 任务卡上写的在做什么，对照开工前说好的清单，再看它改的文件在不在任务卡写的范围里，对不上就标红。这要靠 AI 开工时登记的任务卡（见[怎么开始用](#start)）；没有任务卡，比如 Codex 的对话，就不会标红。让它停下，还是同意加进来，由你决定。

![动图：报表不在清单里。AI 一开始做报表，查看报表、生成报表、统计结果三块就变红，标着「计划外」](https://waylook-media.wayjet.io/loop-drift-zh.e1bedf83.webp)

<sub>和上面菜单栏那张是同一个例子：报表不在这一版的清单上。AI 一开始做报表，这几块马上标红。图里的功能只是举例。</sub>

**你按了「发送」，话才会交出去。** 要让 AI 停下、说清楚或者接着改，WayLook 会把要说的话写好。你看过、按了「发送」，它按发到哪里分别处理：
- 已经开着的对话：把这段话放进剪贴板，再把那个对话的窗口调到前面，由你粘贴、发出。Codex 的对话调不到前面，要你自己切过去粘贴。
- 在 VS Code 里新开一个对话：在对应项目的窗口里开一个新标签，把这段话填好，由你在 VS Code 里再按一次发送。
- 在 Claude 桌面版里新开一个对话：打开对应的项目文件夹，这段话放在剪贴板里，由你粘贴、发出。
- 在终端里新开一个对话：只有这一种会直接带着这段话开始。

你按「发送」之前，WayLook 不会给 AI 发任何东西。

<a id="cost"></a>

## 额度花在哪个项目，一眼看清

**AI 干活要花额度，用完就得停工**

额度按 token 算（大白话：AI 每读写一小段字，就记一次数）。WayLook 按天、按项目记下 Claude Code 和 Codex 用了多少。Claude Code 的还分得清多少真的写了代码，多少只是在讨论；Codex 的 token WayLook 不按文件类别（代码、文档……）分，所以在柱子上单独一段。把每天的柱子换成「按来源」，还分得清活是在哪里干的，比如 VS Code 里还是 Claude 桌面版里的 Claude Code，桌面版、VS Code 里还是自动跑的 Codex；在终端里直接对话的 Claude Code 算在「Claude Code（其他）」里。Claude 桌面版里的聊天不写进这些记录，所以不算在内。哪个项目最费、哪天用得最猛，看一眼就知道该不该收一收。

旁边是额度：每个 Claude 账号一周额度用了几成、几点重置，5 小时额度用了几成；Codex 每个额度窗口用了几成、几点重置；Mac 上装了 Grok 应用的话，还有 Grok 这一周的额度（Grok 应用替几个账号存了数时，显示它最近读到的那一份）。WayLook 不拿账号凭证去向这些服务查询，所以这些数只和各家工具上次存下的一样新：Claude Code 在你打开 `/usage` 时存，Codex 每次回复时存，Grok 应用开着时存。想让 Claude 的数每次回复都跟着更新，就接上状态栏（见[怎么开始用](#start)）。在额度页还能打开一个提醒：某个 Claude 账号这一周用到 80% 和 95% 时发通知；不打开就不发。

![本周用了 503,000 token，按天分成写代码、写文档和讨论三种颜色，下面按项目列出占比](https://waylook.wayjet.io/assets/cost.webp)

<sub>本周用了 503,000 token，按天分成写代码、写文档和讨论三种颜色，下面按项目列出占比。图里的数字只是举例。</sub>

## 哪些数据会离开这台 Mac？

**你的代码、对话和用量都留在本机**

WayLook 不会把你的代码、对话和用量传出去，也不读你的账号密码。只有你按下「发送」的那句话，会交给你自己在用的 Claude 或 Codex。

它自己只会为两件事联网。第一件是用 `npm audit` 或 `pnpm audit`，到公开的漏洞名单里查你的软件用到的现成零件有没有问题。这一步不经过任何 AI，只发依赖清单（`package.json` 里的项目名、版本和跟零件有关的几项，加上锁文件），不发代码。查询交给你本机的 npm 或 pnpm 去做，发到哪个源由它们自己的设置决定，没设过就是 npm 的公开漏洞库。WayLook 不改这项设置；查的时候只把上面那份依赖清单放进一个临时文件夹，项目里的其他文件和设置（比如项目自己的 `.npmrc`、`pnpm-workspace.yaml`）都不带过去。要指定源，请写在 npm 或 pnpm 的用户设置里（比如 `~/.npmrc`）：WayLook 不一定拿得到你在终端里设的环境变量（比如开机自动打开时）。npm、pnpm 运行时自己也可能联网，比如 npm 到上面那个源查自己有没有新版本、corepack 第一次运行时从 npm 的公开源下载 pnpm 本身（corepack 不看 `~/.npmrc`）；这两种请求不带你的项目内容。什么时候查：你打开某个项目的「系统结构」页时，离这个项目上次查过满一天才会再查；你在页面「诊断」一栏按「现在检查」时也会查一次。

第二件是到 GitHub 查项目自动检查（GitHub Actions）的结果，只查 `.github/workflows` 里有检查文件、`origin` 远端在 GitHub 上的项目。WayLook 用你本机的 `gh` 和它的登录运行 `gh run list`（`gh` 装在 `/opt/homebrew/bin` 或 `/usr/local/bin` 里才用）。发给 GitHub 的只有「账号/仓库」形式的仓库名和当前分支的名字，不发代码，也不发提交号。这条分支最新的 100 次运行够不到 15 天前的 UTC 零点时，WayLook 会接着问到那时为止更早的运行，要问几次就问几次，所以也会发一段时间范围：从那个零点，到它手上最早那次运行的时间。查回来的结果带着提交号，WayLook 在本机拿它跟你当前取出的那个提交比对。什么时候查：打开 WayLook 后第一次看某个项目的「系统结构」页时查一次，之后每个项目每小时最多一次，点那里的「现在检查」会马上再查；下面那个开关关着时不查（之前查到的结果照旧留在页面上）。开关重新打开以后，如果这次打开 WayLook 以来还没在开关开着时为这个项目查过，下一次看就会查，不然要等离上一次去查满一小时（没查、这次没查到也算一次）。`gh` 不在上面那两个文件夹里，「诊断」里会写没查；问的时候出错（比如没联网、`gh` 没登录，或者 `gh` 版本太旧），会写这次没查到。

两件事用同一个开关：不想让它联网，就在设置（⌘,）里关掉「联网查依赖漏洞和自动检查」。关掉以后它自己不会联网，按「现在检查」也只在本机扫。

它读这几个地方，只读不改：

- 你选的项目文件夹（第一次打开时选，设置里能改）：直接放在里面的每个 git 仓库的文件和提交记录（不往更深的子文件夹里找）；
- Claude Code 在本机留的对话记录：`~/.claude/projects` 和 `~/.claude/sessions`；
- Codex 在本机留的对话记录：`~/.codex/sessions` 和 `~/.codex/archived_sessions`（压缩过的也读），以及 `~/.codex/session_index.jsonl` 里的对话名；
- 设置里的「多账号文件夹」，设了才读：里面每个 `<名字>/.claude` 算一个 Claude 账号。每个账号读这几样：它的 `sessions` 文件夹（开着哪些对话、各自在干活还是在等你）、它的 `.claude.json`（见下一条）、状态栏替它记下的数，还有它的 `projects` 文件夹里各项的名字、关掉的对话的记录文件还在不在其中某个文件夹里（都不打开）。VS Code 的数据文件夹要是也放在里面，照下面 VS Code 那一条读。对话记录只从 `~/.claude/projects` 读，所以一个账号的 `projects` 文件夹就是 `~/.claude/projects`（比如做个链接指过去）时，它的 token 才算进去，它的对话才显示从记录里读的细节，比如改了哪些文件；
- 每个 Claude 账号的 `.claude.json`（主账号是 `~/.claude.json`）里，只读 Claude Code 上次打开 `/usage` 时存下的用量（`cachedUsageUtilization` 这一项）。WayLook 只把这一项单独取出来；文件里其余的内容，包括你的账号名和邮箱，都不解析、不保存；
- 装了 Grok 应用的话：`~/Library/Application Support/Grok Bot/sand-client-persistence` 里只读存着这一周用量的文件（Grok 应用替哪个账号存了，就有哪个账号的一份）。那里其余的文件存着你的 Grok 对话和登录状态，一个都不打开；
- VS Code 的数据文件夹 `~/Library/Application Support/Code`（或者你用 `--user-data-dir` 指定的文件夹）里的日志和工作区记录：认出哪个窗口开着哪个项目；
- 正在运行的程序的命令行和打开的文件：认出哪个 AI 对话在哪个窗口、哪个终端里（命令行后面跟着的环境变量不解析、不保存）；
- 本机正在运行的进程列表：每个进程的名字、父进程、启动时间、CPU 时间和内存，以及整台 Mac 的 CPU 和内存用量，用来显示每个对话的命令开着哪些进程。这一项不读进程的参数；
- `~/.nvm/versions/node`：给查依赖漏洞找一个 node，npm 要靠它运行；应用自己别的地方都不运行 node（装了多个版本时用版本号最大的那个；那里没有，就依次找 `/opt/homebrew/bin/node`、`/usr/local/bin/node`、`/usr/bin/node`，用第一个找到的。查漏洞用选中的那个 node 旁边的 npm，pnpm 先用它旁边的，没有再用 Homebrew 装在 `/opt/homebrew` 里的）。

它往自己的数据文件夹里写（默认是 `~/Library/Application Support/WayLook`，设置里能改）：AI 登记的任务卡、发现的问题、关掉的 Claude Code 对话留下没做完的活、缓存、运行记录，以及它往 `CLAUDE.md` 里加了哪几句（见下文），好在移除时把每个文件恢复原样。每条没做完的活记这几样：对话编号；属于哪个账号（多账号文件夹里的文件夹名，主账号记 `default`）；Claude Code 记下的启动方式（比如 VS Code 插件、桌面版、命令行，或者调用 Claude Code 的程序）；在哪个文件夹干活、项目和标题；做到哪一步、做完了几步、一共几步；什么时候关的。在 VS Code 插件里，或者在 VS Code、Cursor、Windsurf、Zed 内置终端里的对话，如果编辑器是用自己指定的数据文件夹启动的，还记下那个数据文件夹。每条留一周，最多留 50 条；对话重新跑起来，或者你点了「不用接着做了」，这条就去掉。查密钥时会在这里临时放一份项目文件的副本，查完就删。查依赖漏洞时，会在系统的临时文件夹里放一份依赖清单，查完就删。它不往你的项目里写任何东西。除了上面说的临时文件夹、下面说的偏好设置和登录项，数据文件夹以外它只改三样。一样是请 Claude Code 报进度的那几句，而且只在你在设置的「让 Claude Code 自己报进度」里按「同意，加上」以后才加：要加的几句话先在那里全文显示，加在 `~/.claude/CLAUDE.md` 和多账号文件夹里每个账号的 `.claude/CLAUDE.md` 末尾，文件还没有就建一个（文件是链接的话，改它指向的那个文件）。文件里原来的内容一字不动；点「移除」就把这几句去掉，为它们新建的文件之后没写进别的内容的话，连文件一起删掉。「移除」靠数据文件夹里的那份记录知道自己加了什么。在设置里换数据文件夹，不会把旧文件夹里的东西搬过去，所以要把 `claude-md-lines.json` 一起挪过去；没有它，「移除」还是会去掉这几句，但会留下加在前面的换行，也不会删掉为它们新建的文件。一样是接状态栏，而且只在你自己运行时才改（见[怎么开始用](#start)）：只改 `~/.claude/settings.json`（或者你用 `--settings` 指定的那份）里的 `statusLine` 这一项，那份文件还没有的话就建一份、里面只有这一项；改之前先在数据文件夹里存一份原来的。还有一样是结束进程，而且只在你在某个对话上按「让它停下…」并确认以后：它给这个对话开的 shell 和它们底下正在运行的所有进程发 SIGTERM，发之前逐个核对还是不是原来那个进程（编号和启动时间都没变）。对话本身照常运行。WayLook 自己的设置（文件夹、开关）存在 macOS 的偏好设置里（`io.wayjet.waylook`）。npm、pnpm 自己会照常在它们的文件夹（例如 `~/.npm`）里记日志和缓存；pnpm 是 corepack 装的话，corepack 也会在自己的文件夹里放缓存。

第一次打开时，它会把自己加进登录项，登录 Mac 后自动打开；不想要就在设置（⌘,）里关掉「开机自动启动」。

为了读你的项目、打开对应的窗口，WayLook 会在你的 Mac 上运行这些程序：git、npm 或 pnpm（查漏洞，用上面找到的 node 运行）、gitleaks（装在 `/opt/homebrew/bin` 或 `/usr/local/bin` 里才用，在本机查有没有把密钥写进代码，不联网）、gh（装在 `/opt/homebrew/bin` 或 `/usr/local/bin` 里才用，查上面说的自动检查结果）、VS Code 的 `code` 命令、macOS 自带的 `open`、`nice` 和 `xcode-select`（看苹果的命令行开发工具装了没有，git 就在里面；没装、你又按了「安装命令行开发工具…」时，用它打开 macOS 的安装程序），以及它们用到的系统 shell（`sh`、`zsh`、`bash`）；在终端里新开对话时，还会运行 `claude`。

<a id="start"></a>

## 怎么开始用

**现在还没有安装包，可以先看视频，再自己编译，或者让 Claude Code、Codex 替你编译**

**先看看它怎么工作。** [介绍视频](https://waylook-media.wayjet.io/intro-zh-h264.34b6e978.mp4)只有 1 分 28 秒；[官网](https://waylook.wayjet.io)上还有动画和一段互动演示。

**等安装包。** 点本页右上角的 Watch → Custom → 勾选 Releases，有新版本时 GitHub 会通知你。点 Star 可以先收藏。

**自己编译。** 需要 Xcode 26 或更新，所以编译用的 Mac 要 macOS 15.6 或更新（较新的 Xcode 26 要 macOS 26.2 或更新）；编译出来的应用设定的最低系统是 macOS 14。目前只在 macOS 27、Apple 芯片的 Mac 上测过。WayLook 运行时要用 git，装了 Xcode 就有。查依赖漏洞还要 Node.js，要另外装（到 [nodejs.org](https://nodejs.org) 下载安装包）。WayLook 写给 AI 的计划指令里也有几步要用它：让 AI 用 `node` 检查计划文件（`plan-check.mjs` 或 `contract-status.mjs`）。没装的话，「诊断」里会写没查成，AI 做不了这几步，别的都照常能用。下面 `bin/` 里的命令用 python3 运行，装了 Xcode 也就有。

```sh
git clone https://github.com/xcodethink/WayLook.git
cd WayLook
./build-app.sh
open build/*.app
```

**或者让 AI 替你编译。** 不用自己敲命令。把下面这句话发给 Claude Code 或 Codex，它会下载、编译、打开 WayLook；每一步动手前，它可能会先请你点允许：

```text
把 https://github.com/xcodethink/WayLook 下载下来，先告诉我放在了哪个文件夹，再照它 README 里「自己编译」下面那四条命令编译好，然后打开这个应用。
```

两种办法都要先装好 Xcode 26 或更新（App Store 里免费）。装好以后先打开一次，让它做完第一次的设置。如果编译还是报错，运行 `xcode-select -p`。显示的路径不在你装的 Xcode 里面（比如结尾是 `CommandLineTools`），就在下载下来的 WayLook 文件夹里运行 `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer ./build-app.sh`，用你装的 Xcode 来编译；Xcode 不在 `/Applications/Xcode.app` 的，换成它的位置。

编译好的应用自带它要运行的脚本，可以挪到「应用程序」文件夹。它不会自己更新：要新版本，就拉一次代码再编译一次。

**让 AI 登记任务卡（可选）。** 看板上每个对话的类型、计划条目、步骤和验收标准，来自 AI 开工时用 `bin/board-card` 登记的任务卡。不登记，看板照样看得到 AI 在改哪些文件、在不在干活，只是少了这些说明，跑偏了也不会标红。WayLook 帮你写好的开工指令里大多已经带着这一句。你自己开的对话，最省事的是设置里的「让 Claude Code 自己报进度」：它先显示要往 Claude Code 每个对话都会读的 `CLAUDE.md` 里加哪几句，你按「同意，加上」才加（改了什么见上文）。这几句写的是应用里面那个 `board-card` 的位置，之后挪了应用，就点「移除」再加一次。也可以自己在项目的 `CLAUDE.md` 里加上这样一句。两种办法都只对 Claude Code 有效，Codex 的对话登记不了任务卡：

```text
三步以上的任务，开工时用 <下载下来的 WayLook 文件夹>/bin/board-card 登记任务卡（格式看 board-card template），每做完一步跑 board-card step <n> done。
```

**或者让 AI 在回复里写一行进度（可选）。** 对话的任务卡没写步骤、或者没有任务卡时，WayLook 显示 AI 最近写的一行进度，比如 `第 3/7 项（数据导入），没有跑偏`，并标明是 AI 自报。Codex 的对话也认。数字后面要紧跟一个表示一份活的字：`项`、`步`、`批`、`件`，或者数字后面直接跟 `（`、`：`；英文写 `step`、`item`、`task`、`part`、`batch` 在前（`Step 3/7`、`Item 2 of 5: schema`）。括号里或冒号后面写的这份活的名字会一起显示。没有任务卡时，后面的话还说明有没有跑偏：写 `没有跑偏`、`没跑偏`、`计划外：无`（英文 `on track`、`no drift`、`not off plan`、`off plan: none`）显示「AI 自报没有跑偏」；写 `跑偏`、`计划外`（英文 `off track`、`off plan`、`drift`、`unplanned`、`outside the plan`）显示「AI 自报有计划外的事」。在 `CLAUDE.md` 里加一句就行：

```text
每做完一步，写一行进度，比如：第 3/7 项（数据导入），没有跑偏。做了计划外的事，写「计划外：」和做了什么。
```

**接上状态栏，让 Claude 的额度更新得更及时（可选）。** 不接的话，额度页上 Claude 的额度只和你上次打开 `/usage` 时一样新；接上以后，每次回复都会带来新的数。`bin/board-statusline` 接在你的状态栏命令前面：Claude Code 送来的内容它原样往后传，所以你的状态栏看起来不变；它只把 5 小时和一周额度的数记进 WayLook 的数据文件夹，送来的其他内容一样都不留。只有在 Claude Code 会运行状态栏命令的地方、而且是用 Claude.ai 套餐的账号，才拿得到这些数。

```sh
bin/board-statusline --show        # 显示现在的状态栏设置，以及 --install 会改成什么；不改任何东西
bin/board-statusline --install     # 先存一份这项设置，再把脚本接到前面
bin/board-statusline --uninstall   # 用存下的那份把设置改回去
```

`--install` 只改 `~/.claude/settings.json` 里的 `statusLine` 这一项，改之前先把原来的存进 WayLook 数据文件夹里的 `backup` 文件夹。另一个 Claude 账号如果有自己的 `settings.json`，加上 `--settings <那个文件>`；这个账号要放在「多账号文件夹」里、是 `<名字>/.claude` 这样的结构，启动 Claude Code 时用的也是这条路径（从多账号文件夹走，不是那里的链接指向的文件夹），`<名字>` 最多 64 个字符，只用字母（各种文字都行，带声调、重音的也行）、数字、`.`、`_`、`-`，以字母或数字开头，而且不叫 `default`（大小写都算；WayLook 用这个名字指你的主账号），它的数才进得了额度页。还没有 `settings.json` 的话，`--install` 会建一份，里面只有状态栏这一项；要是连它所在的文件夹都没有，`--install` 什么都不写，并告诉你。`settings.json` 的排版不是 Claude Code 自己写的那种（比如你手动改过缩进），`--install` 和 `--uninstall` 都不改它，并告诉你；`--show` 会先告诉你。想手动改回状态栏，原来的那份就在那个 `backup` 文件夹里。这几条命令要在下载下来的 WayLook 文件夹里运行；接上以后别挪这个文件夹：设置里写的是这里的脚本。脚本被挪走或删掉，你的状态栏照样能用，只是不再有新的数。

**设置里没有开关的两项（可选）。** 在终端里设，设完退出 WayLook 再打开。

```sh
defaults write io.wayjet.waylook ruleRepos -array my-skills my-agents   # 项目文件夹里的文件夹名
defaults write io.wayjet.waylook planFolder ~/my-plan-rules/version      # 你自己那份 plan 里的 version 文件夹
```

- `ruleRepos`：项目文件夹里只放给 AI 的规则的仓库，比如技能、智能体的定义。额度页把在这些仓库里的改动算作「规则与配置」，不算代码。只写文件夹名，不写路径。
- `planFolder`：你自己那份版本计划规则和检查里的 `version` 文件夹。要复制整个 `plan` 文件夹，不能只复制 `plan/version`：`contract-status.mjs` 还要读 `../system/p1-tiers.mjs`。WayLook 改用这一份：用 macOS 自带的 JavaScript 引擎运行这一份里的 `contract-status.mjs`，在「计划与提交」里运行它的 `plan-check.mjs`，「诊断」载入它的 `../system/p1-tiers.mjs`。所以只指向你信得过的那份。

想换回默认的，运行 `defaults delete io.wayjet.waylook ruleRepos`（或 `planFolder`）。

**`bin/board-card` 认的环境变量（可选）。** `board-card` 顺着上级进程找它属于哪个 Claude Code 对话。找不到时，用 `WAYLOOK_SESSION_ID` 里设的会话编号；这个也没设，就停下，并告诉你可以设它。

**看 WayLook 自己运行得怎么样（可选）。** `bin/board-health` 读 WayLook 在自己数据文件夹里每分钟记的一行运行记录，打出这次开了多久、CPU 用了多少、最长一次没反应有多久、内存，以及有没有意外退出过；加 `--all` 看最近所有的记录，不只这一次打开以来的。

## 常见问题

**试用之前，大家最常问的几件事**

**支持哪些 AI 工具？**
Claude Code 和 Codex 的对话都能看到，两者用的 token 都算。额度页上还显示每个 Claude 账号、Codex 和 Grok 的额度用了几成。Grok 在那里只显示这一周的额度：WayLook 不显示 Grok 的对话，也不算 Grok 的 token。

**WayLook 会替我操作 AI 吗？**
不会。它只把话写好，你看过、按了「发送」才会交出去。

**一定要联网吗？**
不用。断网时照常能用，只有查依赖漏洞和到 GitHub 取自动检查结果这两项要联网，设置里一个开关就能都关掉。

**有 Windows 或 Linux 版吗？**
没有，只有 Mac 版。

**界面有哪些语言？**
九种：简体中文、繁体中文、英文、日文、韩文、西班牙文、法文、印地文和阿拉伯文（阿拉伯文从右往左排）。简体中文是原文，另外八种是机器翻译，还没有人校对过，「设置」›「语言」里每一种旁边都写着。选「跟随系统」时，Mac 首选语言列表里排第一的是简体或繁体中文（哪个地区的都算），就显示简体中文，是其他语言就显示英文；在 macOS 的「语言与地区」设置里单独给 WayLook 设的语言，在这个列表里排第一。另外几种在「设置」里选。它写给 AI 的指令，简体中文界面下是中文，其他语言下都是英文，繁体中文也是。其他语言的界面里还有少数地方是中文，比如任务卡（显示 AI 写进去的原文，登记工具目前要求写中文），以及 WayLook 的工具要求原样写的几个固定词，比如 `高`（high）；`bin/` 里的 `board-*` 脚本输出的提示也是中文。

**图里的项目和数字是真的吗？**
不是。这里和官网上的图都是示意图，功能和数字只是举例。WayLook 画的是你自己的软件。

## 写文章、做视频介绍 WayLook

**介绍文字、事实、视频和图片都整理好了**

见 [PRESSKIT.zh-CN.md](PRESSKIT.zh-CN.md)：几种长度的介绍文字、哪些话能说、哪些话不能说、视频和图片的地址和使用许可。

## 参与和反馈

**欢迎报错、提建议和方案**

程序出错请在 [Issues](https://github.com/xcodethink/WayLook/issues) 里报，建议和方案（WayLook 该怎么做）请在 [Discussions](https://github.com/xcodethink/WayLook/discussions) 里提，中文英文都可以。现在暂时不接收代码合并请求（Pull Request）。

安全问题请按 [SECURITY.zh-CN.md](SECURITY.zh-CN.md) 私下报告，不要开公开 Issue。

## 协议

**代码开源，WayLook 的名字和图标不随协议授权**

Copyright (c) 2026 xcodethink

代码按 MIT 协议发布，全文见 [LICENSE](LICENSE)。

WayLook 的名字和图标不随协议授权。改过的版本再发布时，请换用别的名字和图标。

用到的第三方代码和它们的协议，见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
