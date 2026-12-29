# WayLook 素材包

给写文章、做视频介绍 WayLook 的博主和媒体。这份素材包里的文字、视频和图片可以直接用，用之前请看下面的「素材使用许可」。

[English](PRESSKIT.md)

## 一句话介绍

**你的 AI，正在偷偷做你没要的功能。**

WayLook 威路客是一个 Mac 应用。你用 Claude Code 或 Codex 让 AI 写软件，它把 AI 在改什么、做到哪了、有没有跑偏、花了多少额度，画成你看得懂的样子。

## 三种长度的介绍文字

### 短（约 60 字）

WayLook 威路客是一个 Mac 应用。用 AI 写软件时，它把 AI 在改什么、做到哪了、有没有跑偏，画成看得懂的图，不用看代码也知道该不该管。

### 中（约 140 字）

AI 写软件越来越强，可大多数人看不见它在改什么，也管不住它往哪走，只好一直点「同意」，最后做出一堆用不上的功能。WayLook 威路客是一个 Mac 应用：它把整个软件画成一张图，AI 改到哪一块，哪一块就亮；开工前先定好这一版做哪几件事、怎样算做完；AI 的任务卡上出现计划外的事，那一块就变红。不用看代码，也知道该不该管。

### 长（约 300 字）

AI 写软件越来越强，可大多数人看不见它在改什么，看不懂它写的，也管不住它往哪走。AI 还常问要不要顺手把别的也做了，问题又短又专业，只好点「同意」，每同意一次就多一件事。几周后才发现，多出来的大多只开了个头，最想要的反而没做完。

WayLook 威路客是一个 Mac 应用，配合 Claude Code 和 Codex 用。它读你电脑上的代码，把整个软件画成一张图，AI 正在改哪一块，哪一块就亮。开工前，由 AI 列出这一版最多 7 件事，每件写清怎样算做完；AI 的任务卡上出现清单以外的活，或改到任务卡范围以外的文件，图上就变红，让它停下还是加进来由你定。它还按天、按项目记下 Claude Code 和 Codex 用了多少 token，并显示 Claude、Codex 的额度各用了几成；装了 Grok 应用的话，还有 Grok 的。

要让 AI 停下或接着改，WayLook 会把话写好，你按了「发送」才交出去。你的代码、对话和用量都留在本机。WayLook 自己的代码按 AGPL-3.0 开源。

## 基本事实

| 项 | 现在 |
| --- | --- |
| 名字 | WayLook，中文名威路客 |
| 是什么 | Mac 应用 |
| 配合的 AI 工具 | Claude Code、Codex：对话、token 和额度。Grok：装了 Grok 应用时，只有这一周的额度 |
| 平台 | 只有 Mac。编译要 macOS 15.6 或更新（Xcode 26 的要求；较新的 Xcode 26 要 macOS 26.2 或更新），编译出来的应用设定的最低系统是 macOS 14；目前只在 macOS 27、Apple 芯片的 Mac 上测过 |
| 界面语言 | 九种：简体中文（原文）、繁体中文、英文、日文、韩文、西班牙文、法文、印地文、阿拉伯文。另外八种是机器翻译，还没有人校对过。选「跟随系统」时，Mac 首选语言列表里排第一的是简体或繁体中文（哪个地区的都算），就显示简体中文，是其他语言就显示英文；在 macOS 的「语言与地区」设置里单独给 WayLook 设的语言，在这个列表里排第一。另外几种在设置里选。其他语言的界面里还有少数地方是中文，比如任务卡 |
| 怎么装 | 还没有安装包；可以从源码编译，也可以让 Claude Code 或 Codex 照 README 里的命令替你编译，两种都要 Xcode 26 或更新 |
| 代码 | 开源，AGPL-3.0-only，https://github.com/xcodethink/WayLook |
| 数据 | 代码、对话和用量不离开本机；它自己只为两件事联网：查依赖漏洞（`npm audit` / `pnpm audit`），到 GitHub 取项目的自动检查结果（`gh run list`） |
| 官网 | https://waylook.wayjet.io ，有 9 种语言 |

## 请这样说，请不要这样说

| 请这样说 | 请不要这样说 | 为什么 |
| --- | --- | --- |
| WayLook 让你看清 AI 在做什么 | WayLook 替你写软件 | 写代码的是 Claude Code 或 Codex |
| 不懂代码，也能一眼看出 AI 跑偏了 | 用了它就能成为开发人员 | WayLook 不写代码，也不教人写代码 |
| AI 一跑偏，你就能看见 | 让 AI 开发快几倍、效率提高几倍 | 没有测过任何速度或效率数字 |
| 界面有九种语言，其中八种是机器翻译、还没有人校对 | 翻译校对过，或是专业翻译 | 只有简体中文是原文 |
| 图和视频是示意画面，数字只是举例 | 真实界面截图、真实数据 | 画面是为了讲清楚重新画的 |
| 「点了九次同意，多出 58 个模块」（官网）和「原计划 3 天 5 个功能，19 天做了 63 个」（视频和 GitHub 上的 README）都是演示用的例子 | 把这组数字当成调查结果转述 | 它不是统计数据 |
| 按了「发送」才交出去：WayLook 把话写好、打开那个窗口，多数由你自己发出 | 一键直接发给 AI | 只有在终端里新开对话时，会直接带着这段话开始 |
| 还没有安装包，可以从源码编译 | 下载就能用 | 现在没有安装包 |
| 只写 Claude Code、Codex、Grok 的名字 | 用它们的标志，或说成合作、推荐 | WayLook 不是 Anthropic、OpenAI 或 xAI 的产品，也没有得到它们的推荐 |
| 不提用户数、下载量、评分 | 任何用户数、下载量、评分 | 没有这些数字 |

## 视频

| 视频 | 时长 | 文件 |
| --- | --- | --- |
| 中文介绍片，4K，H.264（大多数播放器和剪辑软件都能打开） | 1 分 28 秒 | https://waylook-media.wayjet.io/intro-zh-h264.34b6e978.mp4 （约 61 MB） |
| 中文介绍片，4K，HEVC（文件更小，Mac 和新设备能放） | 1 分 28 秒 | https://waylook-media.wayjet.io/intro-zh.b9c9be0f.mp4 （约 43 MB） |
| 英文介绍片，4K，H.264 | 1 分 31 秒 | https://waylook-media.wayjet.io/intro-en-h264.22c7bedf.mp4 （约 62 MB） |
| 英文介绍片，4K，HEVC | 1 分 31 秒 | https://waylook-media.wayjet.io/intro-en.4206cadc.mp4 （约 44 MB） |

短版和功能片段，1080p，H.264，声音和完整版一样：

| 视频 | 时长 | 文件 |
| --- | --- | --- |
| 中文短版 | 32 秒 | https://waylook-media.wayjet.io/short-zh-30s.3063fd95.mp4 |
| 中文短版 | 16 秒 | https://waylook-media.wayjet.io/short-zh-15s.145ac6fe.mp4 |
| 英文短版 | 35 秒 | https://waylook-media.wayjet.io/short-en-30s.77d09f3a.mp4 |
| 英文短版 | 18 秒 | https://waylook-media.wayjet.io/short-en-15s.e02c9ffb.mp4 |
| 片段：原计划 3 天做 5 个功能，一路点「同意」19 天做了 63 个（数字只是举例） | 中文 7 秒 · 英文 8 秒 | 中文 https://waylook-media.wayjet.io/clip-zh-problem.09dc62ed.mp4 · 英文 https://waylook-media.wayjet.io/clip-en-problem.6808b02a.mp4 |
| 片段：AI 在改哪儿，结构图上哪儿就亮 | 5 秒 | 中文 https://waylook-media.wayjet.io/clip-zh-map.4c188afb.mp4 · 英文 https://waylook-media.wayjet.io/clip-en-map.cb679aa0.mp4 |
| 片段：点开菜单栏，看哪个 AI 在干活、哪个在等你回话 | 5 秒 | 中文 https://waylook-media.wayjet.io/clip-zh-menu.a5d735d2.mp4 · 英文 https://waylook-media.wayjet.io/clip-en-menu.94685d37.mp4 |
| 片段：AI 跑去做计划外的报表，图上马上标红 | 中文 8 秒 · 英文 9 秒 | 中文 https://waylook-media.wayjet.io/clip-zh-drift.d2197044.mp4 · 英文 https://waylook-media.wayjet.io/clip-en-drift.3adc936b.mp4 |

- 字幕在画面里，静音也能看懂。
- 配乐：sdacfn《256x Oversampling》，CC0 1.0（放弃全部版权），https://opengameart.org/content/256x-oversampling 。CC0 不要求署名，我们还是写上；转发时请保留这一行。字幕和标题的字体是 Inter、Noto Sans SC、JetBrains Mono，都按 SIL Open Font License 1.1。
- 片子里的界面是为了讲清楚重新画的示意，不是应用的真实截图。
- 片头第一句「AI 写软件，越来越厉害」讲的是背景，不是 WayLook 的功能。做封面时请不要只截这一帧，免得被看成「WayLook 替你写软件」。

## 图片

都是示意图，功能和数字只是举例。中文版在 `https://waylook.wayjet.io/assets/`，英文版在 `https://waylook.wayjet.io/assets/en/`，文件名相同。

| 文件 | 画的是什么 |
| --- | --- |
| `board.webp` | 工作看板：上面是做完几件、今天用掉多少额度、谁在干活；下面是软件的结构图，计划外的积分系统标成红色 |
| `plan.webp` | 这一版的清单有五件事，计划外的新想法放在下面的停车场 |
| `scope.webp` | 说好的路线是登录、首页、搜索、数据报表，AI 拐去做计划里没有的积分系统，标成红色 |
| `cost.webp` | 一周的额度用量，按天分成写代码、写文档和讨论，下面按项目列出占比 |

不分语言的：

| 文件 | 画的是什么 |
| --- | --- |
| https://waylook.wayjet.io/assets/full.webp | 左边是原计划：五个功能全部做完；右边是一直点「同意」以后：同一台机器被六十多个刚开了头的模块埋住 |
| https://waylook.wayjet.io/assets/share.jpg | 分享图，1200×630 |
| https://waylook.wayjet.io/assets/icon-180.png | 图标，180×180 |

## 素材使用许可

- 在介绍、评测、教程和新闻里，可以免费使用本页的文字、视频和图片，可以剪辑，可以配上你自己的讲解。
- 请保留「示意图」「数字只是举例」这类说明，不要把示意画面说成真实界面。
- 不能用来宣传别的产品，不能暗示跟 WayLook 有合作或得到认可，不能转卖。
- WayLook 的名字和图标可以用来指代 WayLook；请不要修改，也不要放进你自己的产品名里。
- 代码的许可另外按 AGPL-3.0-only，见 [LICENSE](LICENSE)。

## 联系我们

想要别的素材、或者对内容有疑问，请在 [Discussions](https://github.com/xcodethink/WayLook/discussions) 里提。Discussions 是公开的，请不要在里面留个人联系方式。
