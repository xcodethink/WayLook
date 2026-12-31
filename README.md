<p align="center">
  <img src="assets/icon.png" width="128" height="128" alt="WayLook icon">
</p>

<h1 align="center">WayLook</h1>

<h3 align="center">Your AI is quietly building things you never asked for.</h3>

<p align="center">
  WayLook turns your software into a live map. The part your AI is working on lights up,<br>
  and when it goes off track, that part turns red. You can see it at a glance, even if you don't read code.<br>
  An open-source Mac app for Claude Code and Codex.
</p>

<p align="center">
  <a href="https://waylook-media.wayjet.io/intro-en-h264.22c7bedf.mp4"><img src="https://img.shields.io/badge/Watch_the_intro-1%3A31-E5484D?style=for-the-badge" alt="Watch the 1:31 intro video"></a>
  <a href="#start"><img src="https://img.shields.io/badge/Get_started-2F81F7?style=for-the-badge" alt="Get started"></a>
  <a href="https://waylook.wayjet.io/en/"><img src="https://img.shields.io/badge/Website-24292F?style=for-the-badge" alt="Website"></a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/works_with-Claude_Code_%26_Codex-8250DF" alt="Works with Claude Code and Codex">
  <img src="https://img.shields.io/badge/build_on-macOS_15.6%2B-black" alt="Build on macOS 15.6 or later">
  <img src="https://img.shields.io/badge/Swift-SwiftUI-F05138" alt="Swift and SwiftUI">
  <img src="https://img.shields.io/badge/telemetry-none-2EA44F" alt="No telemetry">
  <img src="https://img.shields.io/badge/license-MIT-blue" alt="License: MIT">
</p>

<p align="center">
  <b>English</b> · <a href="README.zh-CN.md">简体中文</a>
</p>

![The work board. At the top: jobs done, today's usage, and who is working. Below: a map of the software, with an unplanned points system marked in red](https://waylook.wayjet.io/assets/en/board.webp)

<sub>The work board. At the top: jobs done, today's usage, and who is working. Below: a map of the software, with an unplanned points system marked in red. The features and numbers are only examples; WayLook draws your own software.</sub>

<table>
  <tr>
    <td width="50%" valign="top">
      <a href="#what"><img src="https://waylook-media.wayjet.io/loop-map-en.69dbb0d1.webp" alt="Animation. The blocks the AI is editing light up on the map"></a><br>
      <b><a href="#what">What is the AI changing?</a></b><br>
      The part it is editing lights up on a map of your software.
    </td>
    <td width="50%" valign="top">
      <a href="#progress"><img src="https://waylook.wayjet.io/assets/en/plan.webp" alt="This version's list of jobs, with new ideas waiting in the parking lot"></a><br>
      <b><a href="#progress">How far along is it?</a></b><br>
      Each job on this version's list says what counts as done.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a href="#drift"><img src="https://waylook-media.wayjet.io/loop-drift-en.ffac5bff.webp" alt="Animation. Work that isn't on the list turns red"></a><br>
      <b><a href="#drift">Is it off track?</a></b><br>
      When the AI's task card shows work that isn't on the list, it turns red right away.
    </td>
    <td width="50%" valign="top">
      <a href="#cost"><img src="https://waylook.wayjet.io/assets/en/cost.webp" alt="This week's token usage, by day and by project"></a><br>
      <b><a href="#cost">How much of my allowance has it used?</a></b><br>
      Claude Code and Codex tokens by day and by project, and how much of each Claude, Codex, and Grok quota is used.
    </td>
  </tr>
</table>

<sub>The two animations are one example: search is being built, and reports aren't on this version's list. The list and usage pictures are a separate example. The features and numbers are only examples.</sub>

## Keep clicking Yes, and you get a pile of features you'll never use

**The AI asks in jargon, so you just agree**

AI keeps getting better at writing software. Yet most people can't see what it is changing, can't read what it writes, and can't steer where it goes. It also goes by its own idea of what you want, and keeps asking whether to add something else along the way. The questions are short and technical, and you don't want to get it wrong, so you click Yes. Every Yes adds one more thing to build.

![Animation. The original plan: 5 features in 3 days, and all 5 work. After all those yeses: 63 features in 19 days, and only 1 works](https://waylook-media.wayjet.io/loop-problem-en.40a101bb.webp)

<sub>The original plan was 5 features in 3 days. After all those yeses, it took 19 days and 63 features, and only one of them works. This is a made-up example, not real statistics.</sub>

At that point, there are only four things you really want to know:

1. [What is the AI changing?](#what)
2. [How far along is it?](#progress)
3. [Is it off track?](#drift)
4. [How much of my allowance has it used?](#cost)

WayLook puts all four on one screen. Even without reading any code, you can tell whether to step in.

<a id="what"></a>

## On a map of your software, the part the AI is changing lights up

**Run several AIs at once and still tell who is working and who is waiting for you**

WayLook reads the code on your computer and draws the whole piece of software as one map, the one at the top of this page. The part the AI is changing glows green. If its task card shows work outside the plan, that part turns red. Click any block to see what it does and what it connects to.

![Animation. On the map, the search page, search service, and search index are lit up while Claude Code edits them, with light moving along the links between them](https://waylook-media.wayjet.io/loop-map-en.69dbb0d1.webp)

<sub>While Claude Code works on search, the search page, the search service, and the search index light up on the map. The features are only examples.</sub>

On each project's System map tab, Diagnostics starts with four lines: the project's serious problems, the results of its automated checks on GitHub, its uncommitted changes, and how far it is from its standard, with an instruction for fixing each gap. Serious problems come from a table you keep in the project at `docs/incidents/active-p1-queue.md`. Section 5 of [the version rules](plan/version/version-rules.md) says how to write each problem's ID and status; Diagnostics also shows its title, from the column whose header contains `title`, `标题` or `问题`, and its date: the first date written as YYYY-MM-DD in the column whose header contains `detected` or `发现`, or, if there is none there, in the ID cell.

Every active Claude Code and Codex conversation shows up in one place: which project it is in, how far along it is, and how many files it has changed. When one stops to wait for your answer, WayLook tells you, so it isn't left idle. If you turn it on (from the gear in the menu bar list, or in Settings), it also sends a macOS notification once one has waited more than 15 minutes.

![Animation. The list under WayLook in the Mac menu bar shows two active sessions: Claude Code is working on search, and Codex is waiting for your reply](https://waylook-media.wayjet.io/loop-menu-en.cd9c94cc.webp)

<sub>From the menu bar: Claude Code is working on search, step 2, on the list. Codex is waiting for your reply: "Should I build reports too?" In this example, reports aren't on this version's list. The features are only examples.</sub>

<a id="progress"></a>

## Agree on what "done" means before work starts

**Without a finish line, AI can keep building forever**

Tell the AI what you want and it lists the jobs for this version: seven at most, each spelling out what it should do and what counts as done. Once you have read the list and said yes, it is settled. Anything the AI adds on its own counts as off track. Ideas that come up along the way aren't lost. They wait in the "parking lot" until this version is finished, and then you choose.

![This version's list has five jobs. New ideas outside the plan sit in the parking lot below](https://waylook.wayjet.io/assets/en/plan.webp)

<sub>This version's list has five jobs. New ideas outside the plan sit in the parking lot below. The features and numbers are only examples.</sub>

**The AI says it's done. Not until you've tried it.** You only have the AI's word for it. What counts as done for each job is written into the list before work starts. You don't need to read code. Just check it against the list. If it works, mark it done. If not, send it back to the AI. The [website](https://waylook.wayjet.io/en/) has an interactive demo where you can try it yourself.

<a id="drift"></a>

## When the AI goes off track, you see it

**AI tends to change direction without telling you**

You ask for search, and partway through, the AI may start building something that isn't on the list. WayLook compares what the AI's task card says it is working on with the list you agreed on, and checks that the files it changes stay inside the scope written on its task card. Anything that doesn't match turns red. This relies on the task card the AI registers when it starts (see [Get started](#start)); without one, for example in a Codex conversation, nothing turns red. Stop it, or add the extra work to the plan: that's your call.

![Animation. Reports weren't on the list. When the AI starts building them, View reports, Build reports, and Totals turn red and are marked "Off the list"](https://waylook-media.wayjet.io/loop-drift-en.ffac5bff.webp)

<sub>The same example as the menu bar above: reports aren't on this version's list. When the AI starts building them, those parts turn red right away. The animation says "Off the list"; in the app the label reads "Off plan". The features are only examples.</sub>

**Nothing goes out until you press Send.** When the AI should stop, explain itself, or keep fixing something, WayLook drafts the message. After you have read it and pressed Send, what happens depends on where it goes:
- A conversation that is already open: WayLook copies the message to your clipboard and brings that conversation's window to the front. You paste it and send it yourself. A Codex conversation can't be brought to the front, so you switch to it yourself and paste.
- A new conversation in VS Code: WayLook opens a new tab in the project's window with the message filled in. You press send in VS Code.
- A new conversation in the Claude desktop app: WayLook opens the project folder there and puts the message on your clipboard. You paste it and send it yourself.
- A new conversation in Terminal: this is the only case where the conversation begins with the message right away.

Until you press Send, WayLook sends nothing to any AI.

<a id="cost"></a>

## See where your AI allowance goes, project by project

**AI work uses up your allowance, and when it runs out, work stops**

Usage is counted in tokens: each small piece of text the AI reads or writes counts as one. WayLook records how much Claude Code and Codex use by day and by project. For Claude Code it also shows how much went into actual code and how much was only discussion; WayLook doesn't sort Codex's tokens by kind of file (code, documents, and so on), so they get a part of the bar of their own. Switch the day bars to By source to tell apart where the work ran, for example Claude Code in VS Code or in the Claude desktop app, and Codex in its desktop app, in VS Code, or as automatic runs; Claude Code used interactively in a terminal counts under Claude Code (other). Chats in the Claude desktop app aren't counted, since they aren't written into these records. One look shows which project uses the most and which day was heaviest, so you know whether to ease off.

Beside that are the quotas: for each Claude account, how much of its weekly limit is used and when it resets, and how much of its 5-hour limit is used; for Codex, how much of each quota window is used and when it resets; and this week's Grok quota if the Grok app is on your Mac (if the Grok app has kept numbers for more than one account, those it read most recently). WayLook doesn't use account credentials to ask these services, so these numbers are only as new as what each tool last saved: Claude Code saves them when you open `/usage`, Codex with each reply, and the Grok app when it is open. To have Claude's numbers come with every reply, hook up the status line (see [Get started](#start)). On the Allowance page you can also turn on a notification for when a Claude account's week reaches 80% and 95%; it is off until you turn it on.

![503,000 tokens used this week, split by day into code, documents, and discussion, with each project's share below](https://waylook.wayjet.io/assets/en/cost.webp)

<sub>503,000 tokens used this week, split by day into code, documents, and discussion, with each project's share below. The numbers are only examples.</sub>

## What data leaves your Mac?

**Your code, conversations, and usage stay on your Mac**

WayLook never sends out your code, conversations, or usage, and it doesn't read your passwords. It passes on only the messages you press Send on, to the Claude or Codex you already use.

It goes online by itself for two things only. The first is running `npm audit` or `pnpm audit` to check public vulnerability lists for problems in the ready-made components your software uses. No AI is involved, and only the dependency lists are sent (your project's name and version and the dependency fields from `package.json`, plus the lockfile), never your code. The check is run by your own npm or pnpm, and their own settings decide which registry it goes to; unless you set one, that is npm's public vulnerability database. WayLook doesn't change that setting. For the check it puts only the dependency lists above into a temporary folder; no other files or settings from your project come along (such as the project's own `.npmrc` or `pnpm-workspace.yaml`). To choose a registry, set it in npm's or pnpm's user-level settings (such as `~/.npmrc`): WayLook may not see environment variables you set in your terminal (for example, when it opens at login). npm and pnpm may also go online on their own while running, for example npm asking that same registry whether there is a newer version of itself, or corepack downloading pnpm itself from the public npm registry the first time it runs (corepack ignores `~/.npmrc`); neither request carries anything from your project. When it checks: when you open a project's System map tab and that project was last checked a day or more ago, and whenever you press Check now under Diagnostics on that page.

The second is asking GitHub for the results of a project's automated checks (GitHub Actions), only for a project that has workflow files in `.github/workflows` and whose `origin` remote is on GitHub. WayLook runs `gh run list` with your own `gh` and its sign-in (only if `gh` is in `/opt/homebrew/bin` or `/usr/local/bin`). GitHub is sent the repository's name in the form account/repository and the current branch's name, never your code or commit IDs. When the newest 100 runs on that branch don't reach back to midnight UTC 15 days ago, WayLook asks for the older runs back to then, in as many questions as it takes, so GitHub is also sent a time range: from that midnight to the time of the oldest run it already has. The results come back with commit IDs, which WayLook compares on your Mac with the commit you have checked out. When it checks: once the first time you open a project's System map tab after WayLook starts, then at most once an hour per project, and whenever you press Check now there; never while the switch below is off (an answer it got before stays on the page). After you turn the switch back on, it checks the next time you look if it hasn't tried that project with the switch on since WayLook started, and otherwise once an hour has passed since it last tried (a try that didn't or couldn't check counts too). If `gh` isn't in either of those two folders, Diagnostics says it didn't check; if asking fails (for example, you're offline, `gh` isn't signed in, or `gh` is too old), it says it couldn't check this time.

One switch covers both: to keep WayLook offline, turn off "Look up dependency vulnerabilities and GitHub check results online" in Settings (⌘,). After that it never goes online by itself, and Check now only scans on your Mac.

It reads these places, and only reads them:

- The projects folder you choose (asked the first time you open WayLook; you can change it in Settings): the files and commit history of each git repository directly in it (it doesn't look in deeper subfolders).
- The conversation records Claude Code keeps on your Mac: `~/.claude/projects` and `~/.claude/sessions`.
- The conversation records Codex keeps on your Mac: `~/.codex/sessions` and `~/.codex/archived_sessions` (compressed ones too), and the conversation names in `~/.codex/session_index.jsonl`.
- The Accounts folder, if you set one in Settings: each `<name>/.claude` in it counts as one more Claude account. From each, WayLook reads its `sessions` folder (which conversations are open, and whether each is working or waiting), its `.claude.json` (below), the numbers the status line keeps for it, and, without opening anything, the names in its `projects` folder and whether a closed conversation's record file is still in one of the folders there. If a VS Code data folder is kept in there too, it is read as the VS Code item below says. Conversation records are read only from `~/.claude/projects`, so an account's tokens are counted, and its conversations show details from those records such as the files they changed, only if its `projects` folder is `~/.claude/projects` (for example, a link to it). If you set no Accounts folder, none are read.
- In each Claude account's `.claude.json` (`~/.claude.json` for your main account), only the usage numbers Claude Code saved the last time you opened `/usage` (the `cachedUsageUtilization` entry). WayLook cuts out that one entry; the rest of the file, which also holds your account name and e-mail, is not decoded or kept.
- If the Grok app is installed: in `~/Library/Application Support/Grok Bot/sand-client-persistence`, only the files that hold this week's usage (one for each account the Grok app kept it for). The other files there, which hold your Grok conversations and sign-in, are not opened.
- The logs and workspace records in VS Code's data folder, `~/Library/Application Support/Code` (or the folder you set with `--user-data-dir`), to tell which window has which project open.
- The command lines and open files of running programs, to tell which AI conversation is in which window or terminal. The environment variables that follow a command line are neither parsed nor kept.
- The list of running processes on your Mac: each one's name, parent process, start time, CPU time and memory, and the Mac's total CPU and memory use, to show what each conversation's commands are running. Process arguments are not read for this.
- `~/.nvm/versions/node`, to find a node for the vulnerability check, which npm runs on; the app itself runs node for nothing else. With several versions installed it uses the highest one; with none there, the first of `/opt/homebrew/bin/node`, `/usr/local/bin/node`, and `/usr/bin/node` that exists. The vulnerability check uses the npm next to the node it picked, and the pnpm next to it or, if there is none, the one Homebrew installed in `/opt/homebrew`.

It writes to its own data folder (`~/Library/Application Support/WayLook` unless you change it in Settings): task cards the AI registers, problems it found, the work closed Claude Code conversations left unfinished, caches, its run record, and a note of the lines it added to `CLAUDE.md` files (below), so that taking them out gives back each file as it was. For each piece of unfinished work it keeps the conversation's ID; the account it belongs to (its folder name in the Accounts folder, or `default` for your main account); how Claude Code says it was started (such as the VS Code extension, the desktop app, the command line, or a program that runs Claude Code); the folder it worked in, its project and title; the step it was on, how many steps were done and how many there are; and when it closed. For a conversation in the VS Code extension, or in the built-in terminal of VS Code, Cursor, Windsurf or Zed, it also keeps that editor's data folder, if the editor was started with a data folder of its own. Each piece is kept for a week, at most 50 at a time, and goes once the conversation is running again or you press No need to carry on. While checking for secrets it puts a temporary copy of the project's files there and deletes it when done. While checking dependencies it puts the dependency lists in the system's temporary folder and deletes them when done. It writes nothing into your projects. Apart from that temporary folder, its preferences and its login item (below), it changes three things outside its data folder. One is the lines that ask Claude Code to report its progress, and only when you press Agree and Add under "Let Claude Code report its own progress" in Settings: it adds them, shown there in full first, to the end of `~/.claude/CLAUDE.md` and of `.claude/CLAUDE.md` in each account in the Accounts folder, making the file if there is none (if it is a link, the file it points to). Nothing else in those files changes, and Remove takes the lines out again, deleting a file it made for them if nothing else was written into it since. Remove knows what it added from the note in the data folder. Changing the data folder in Settings doesn't move anything out of the old one, so move `claude-md-lines.json` over too; without it Remove still takes the lines out, but leaves the line break it put before them and doesn't delete a file it made for them. Another is the status line hookup, and only if you run it yourself (see [Get started](#start)): it changes only the `statusLine` entry in `~/.claude/settings.json`, or in the file you name with `--settings` (if that file isn't there yet, it makes one holding only that entry), after keeping a copy of the entry in the data folder. The third is ending processes, and only when you press Stop it… on a conversation and confirm: it sends SIGTERM to the shells that conversation started and everything running under them, after checking that each is still the same process (same number and start time). The conversation itself keeps running. WayLook's own settings (folders and switches) live in macOS's preferences, under `io.wayjet.waylook`. npm and pnpm keep their usual logs and caches in their own folders, such as `~/.npm`; if corepack installed your pnpm, corepack also keeps a cache in its own folder.

The first time you open it, it adds itself to your login items so it opens when you log in. To stop that, turn off "Open at login" in Settings (⌘,).

To read your projects and open the right windows, WayLook runs these programs on your Mac: git, npm or pnpm (for the vulnerability check, on the node found above), gitleaks (only if it is in `/opt/homebrew/bin` or `/usr/local/bin`; it checks locally for secrets written into code and does not go online), gh (only if it is in `/opt/homebrew/bin` or `/usr/local/bin`; for the automated-check results above), VS Code's `code` command, and macOS's own `open`, `nice` and `xcode-select` (to see whether Apple's command line developer tools, which bring git, are there; when they aren't and you press Install Command Line Developer Tools…, it opens macOS's installer for them), along with the system shells they use (`sh`, `zsh`, and `bash`). When it starts a new conversation in Terminal, it also runs `claude`.

<a id="start"></a>

## Get started

**There is no installer yet. Watch the video first, then build it yourself or have Claude Code or Codex build it for you**

**See how it works.** The [intro video](https://waylook-media.wayjet.io/intro-en-h264.22c7bedf.mp4) is only 1 minute 31 seconds long. The [website](https://waylook.wayjet.io/en/) also has animations and an interactive demo.

**Wait for the installer.** Click Watch at the top right of this page, choose Custom, and check Releases. GitHub will tell you when a new release comes out. You can also star the repository to keep it handy.

**Build it yourself.** You need Xcode 26 or later, so the Mac you build on needs macOS 15.6 or later (newer Xcode 26 releases need macOS 26.2 or later). The app itself is set to run on macOS 14 or later, but so far it has only been tested on Apple silicon Macs running macOS 27. At run time it needs git, which comes with Xcode. The dependency vulnerability check also needs Node.js, which you install separately (download the installer from [nodejs.org](https://nodejs.org)). So do some steps in the plan instructions WayLook writes for an AI, which ask it to check the plan file with `node` (`plan-check.mjs` or `contract-status.mjs`). Without Node.js, Diagnostics says it couldn't check, the AI can't do those steps, and everything else works. The commands in `bin/` below run on python3, which also comes with Xcode.

```sh
git clone https://github.com/xcodethink/WayLook.git
cd WayLook
./build-app.sh
open build/*.app
```

**Or have your AI build it.** You don't have to type the commands yourself. Paste this into Claude Code or Codex, and it will download WayLook, build it, and open it. It may ask you to allow each step first:

```text
Download https://github.com/xcodethink/WayLook, tell me which folder you put it in, and build it with the four commands under "Build it yourself" in its README. Then open the app.
```

Either way, you need Xcode 26 or later on your Mac (free on the Mac App Store). Open it once after installing it, so it can finish setting up. If the build still stops with errors, run `xcode-select -p`. If the path it prints is not inside the Xcode you installed (for example, it ends in `CommandLineTools`), build with that Xcode: in the WayLook folder you downloaded, run `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer ./build-app.sh`, with your Xcode's location in place of `/Applications/Xcode.app` if it is elsewhere.

The built app carries the scripts it runs, so you can move it to Applications. It doesn't update itself: for a newer version, pull and build again.

**Have the AI register a task card (optional).** The type, plan item, steps, and acceptance criteria shown for each conversation come from a task card the AI registers with `bin/board-card` when it starts. Without one, WayLook still shows which files the AI is changing and whether it is working; you just don't get these notes, and nothing turns red when it goes off track. Most of the instructions WayLook drafts for starting work already include this. For conversations you start yourself, the quickest way is "Let Claude Code report its own progress" in Settings: it shows the few lines it would add to the `CLAUDE.md` Claude Code reads in every conversation, and adds them only when you press Agree and Add (see what it changes above). The lines name the `board-card` inside the app, so if you move the app afterwards, press Remove and add them again. Or add a line like this to a project's `CLAUDE.md` yourself. Either way this works for Claude Code only; Codex conversations can't register task cards.

```text
For tasks with three or more steps, register a task card with <the WayLook folder you downloaded>/bin/board-card when you start (see board-card template for the format), and run board-card step <n> done after each step.
```

**Or have the AI write a progress line in its replies (optional).** When a conversation's task card has no steps, or there is no card, WayLook shows the last progress line the AI wrote, such as `Step 3/7 (data import), on track`, marked as the AI's own report. This works for Codex too. The numbers have to come right after a word for a piece of work: `step`, `item`, `task`, `part` or `batch` (`Step 3/7`, `Item 2 of 5: schema`), or in Chinese `第 3/7 项` with `项`, `步`, `批` or `件`, or with `（` or `：` straight after the numbers. A name for the work in brackets or after a colon is shown with it. Without a task card, the words that follow also say whether the AI is on course: `on track`, `no drift`, `not off plan` or `off plan: none` (in Chinese `没有跑偏`, `没跑偏` or `计划外：无`) show "AI reports it's on track"; `off track`, `off plan`, `drift`, `unplanned` or `outside the plan` (in Chinese `跑偏` or `计划外`) show "AI reports off-plan work". A line like this in `CLAUDE.md` asks for it:

```text
After each step, write one line like: Step 3/7 (data import), on track. If you did anything not on the plan, write off plan: and what it was.
```

**Hook up the status line for fresher Claude quota numbers (optional).** Without it, the Claude quota on the Allowance page is only as new as the last time you opened `/usage`. With it, the numbers come with every reply. `bin/board-statusline` goes in front of your status line command: it passes on what Claude Code sends unchanged, so your status line looks the same, and keeps only the 5-hour and weekly quota numbers in WayLook's data folder. Nothing else from what Claude Code sends is kept. It only gets numbers where Claude Code runs status line commands, and only for accounts on a Claude.ai plan.

```sh
bin/board-statusline --show        # shows the status line setting now and what --install would change; changes nothing
bin/board-statusline --install     # keeps a copy of that setting, then puts the script in front
bin/board-statusline --uninstall   # puts the setting back from that copy
```

`--install` changes only the `statusLine` entry in `~/.claude/settings.json`, and keeps the copy in the `backup` folder inside WayLook's data folder first. For another Claude account that has a `settings.json` of its own, add `--settings <that file>`; its numbers reach the Allowance page only if that account sits in the Accounts folder as `<name>/.claude` and Claude Code is started with that path (through the Accounts folder, not the folder a link there points to), with a `<name>` of up to 64 characters (letters of any language, accents included, numbers, `.`, `_` and `-`) that starts with a letter or number and isn't `default` in any capitalization (WayLook uses that name for your main account). If there is no `settings.json` yet, `--install` makes one that holds only the status line; if the folder it would go in doesn't exist either, `--install` writes nothing and says so. If a `settings.json` isn't laid out the way Claude Code writes it (for example, you changed its indentation by hand), `--install` and `--uninstall` leave it alone and say so, and `--show` tells you before you try; to put the status line back by hand, the copy is in that `backup` folder. Run these in the WayLook folder you downloaded, and keep the folder where it is afterwards: the setting points to the script there. If the script is moved or deleted, your status line still works, but the numbers stop coming.

**Two settings without a switch in Settings (optional).** Set them in Terminal, then quit and reopen WayLook.

```sh
defaults write io.wayjet.waylook ruleRepos -array my-skills my-agents   # folder names in your projects folder
defaults write io.wayjet.waylook planFolder ~/my-plan-rules/version      # the version folder in your own copy of plan
```

- `ruleRepos`: repositories in your projects folder that hold only instructions for the AI, such as skills or agent definitions. On the Allowance page, edits in them count as Rules and settings instead of code. Give folder names only, not paths.
- `planFolder`: the `version` folder in your own copy of the version-plan rules and checks. Copy the whole `plan` folder, not only `plan/version`: `contract-status.mjs` also loads `../system/p1-tiers.mjs`. WayLook uses that copy instead: it runs the copy's `contract-status.mjs` with macOS's own JavaScript engine, runs its `plan-check.mjs` from the Plan & commits tab, and loads its `../system/p1-tiers.mjs` for Diagnostics. So point it only at a copy you trust.

To go back to the default, run `defaults delete io.wayjet.waylook ruleRepos` (or `planFolder`).

**An environment variable for `bin/board-card` (optional).** `board-card` finds the Claude Code conversation it belongs to through its parent processes. If it finds none, it uses the session ID in `WAYLOOK_SESSION_ID`; if this isn't set either, it stops and says you can set it.

**Seeing how WayLook itself is running (optional).** `bin/board-health` reads the line WayLook writes into its own data folder each minute, and prints how long it has been open, its CPU use, its longest freeze, its memory, and whether it quit unexpectedly. With `--all` it covers every recent record, not only those since the latest launch. It prints in Chinese for now.

## FAQ

**What people ask before trying WayLook**

**Which AI tools does it work with?**
It shows Claude Code and Codex conversations, and counts the tokens both use. On the Allowance page it also shows how much of each Claude account's, Codex's, and Grok's quota is used. Grok shows only its weekly quota there: WayLook doesn't show Grok conversations or count Grok tokens.

**Will WayLook control the AI for me?**
No. It only drafts the message. Nothing goes out until you have read it and pressed Send.

**Does it need an internet connection?**
No. Offline, everything works except the vulnerability check and the GitHub Actions results; one switch in Settings turns both off.

**Is there a Windows or Linux version?**
No. WayLook is Mac only.

**Which languages is the interface in?**
Nine: Simplified Chinese, Traditional Chinese, English, Japanese, Korean, Spanish, French, Hindi and Arabic, which reads right to left. Simplified Chinese is the original. The other eight are machine translations that no one has checked yet, and Settings › Language says so next to each. With Use system setting, WayLook shows Simplified Chinese when the first language in your Mac's list is Simplified or Traditional Chinese (for any region) and English for any other language; a language you set for WayLook alone in macOS's Language & Region settings comes first in that list. Pick one of the others in Settings. Instructions it writes for an AI are in Chinese when the page is in Simplified Chinese and in English in every other language, Traditional Chinese included. A few places still show Chinese in the other languages, for example task cards, which show what the AI wrote (the card tool currently asks for Chinese), and some fixed words WayLook's tools need exactly as written, such as `高` (high). The `board-*` scripts in `bin/` also print their messages in Chinese.

**Are the projects and numbers in the pictures real?**
No. The pictures here and on the website are illustrations; the features and numbers are only examples. WayLook draws your own software.

## Writing about WayLook or making a video?

**Descriptions, facts, videos, and images are ready for you**

See [PRESSKIT.md](PRESSKIT.md): descriptions in several lengths, what you can and can't say, where to get the videos and images, and how you may use them.

## Feedback and contributing

**Bug reports, ideas and proposals are welcome**

Report bugs in [Issues](https://github.com/xcodethink/WayLook/issues), and share ideas or proposals for how WayLook should work in [Discussions](https://github.com/xcodethink/WayLook/discussions), in English or Chinese. We aren't accepting pull requests yet.

To report a security problem, follow [SECURITY.md](SECURITY.md) and report it privately. Please don't open a public issue.

## License

**The code is open source; the WayLook name and icon are not part of the license**

Copyright (c) 2026 xcodethink

The code is released under the MIT License. See [LICENSE](LICENSE) for the full text.

The WayLook name and icon are not covered by the license. If you publish a modified version, please use a different name and icon.

Third-party code used in WayLook, and its licenses, are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
