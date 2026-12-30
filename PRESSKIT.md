# WayLook press kit

For bloggers, creators, and journalists writing about WayLook or making a video about it. You can use the text, videos, and images in this kit right away. Before you do, please read "How you may use these materials" below.

[简体中文](PRESSKIT.zh-CN.md)

## WayLook in one sentence

**Your AI is quietly building things you never asked for.**

WayLook is a Mac app. You let Claude Code or Codex write your software; WayLook shows you, in plain pictures, what the AI is changing, how far along it is, whether it has gone off track, and how much of your allowance it has used.

## Descriptions in three lengths

### Short (about 45 words)

WayLook is a Mac app for people who build software with AI. It shows, in plain pictures, what the AI is changing, how far along it is, and whether it has gone off track. Even without reading any code, you can tell whether to step in.

### Medium (about 100 words)

AI keeps getting better at writing software, but most people can't see what it is changing or steer where it goes. So they keep clicking Yes and end up with a pile of features they'll never use. WayLook is a Mac app that draws your whole piece of software as one map. The part the AI is changing lights up. Before work starts, you agree on the jobs for this version and what counts as done. If the AI's task card shows work outside the plan, that part turns red. Even without reading any code, you can tell whether to step in.

### Long (about 250 words)

AI keeps getting better at writing software. Yet most people can't see what it is changing, can't read what it writes, and can't steer where it goes. The AI keeps asking whether to add something else along the way. The questions are short and technical, so you click Yes, and every Yes adds one more thing to build. Weeks later you find out that most of the extras were barely started, and the things you wanted most aren't finished.

WayLook is a Mac app that works alongside Claude Code and Codex. It reads the code on your computer and draws the whole piece of software as one map; the part the AI is changing lights up. Before work starts, the AI lists up to seven jobs for this version, each spelling out what counts as done. If the AI's task card shows work outside the list, or the AI changes files outside the card's scope, the map turns red, and you decide whether to stop it or add it to the plan. WayLook also records how many tokens Claude Code and Codex use, by day and by project, and shows how much of each Claude and Codex quota is used, and of Grok's if the Grok app is installed.

When the AI should stop or keep going, WayLook drafts the message; nothing goes out until you press Send. Your code, conversations, and usage stay on your Mac. WayLook's code is open source under the MIT License.

## Fact sheet

| | Today |
| --- | --- |
| Name | WayLook (Chinese name: 威路客) |
| What it is | A Mac app |
| Works with | Claude Code and Codex: conversations, tokens, and quota. Grok: its weekly quota only, if the Grok app is installed |
| Platform | Mac only. Building needs macOS 15.6 or later (for Xcode 26; newer Xcode 26 releases need macOS 26.2 or later); the app is set to run on macOS 14 or later. So far only tested on Apple silicon Macs running macOS 27 |
| Interface language | Nine: Simplified Chinese (the original), Traditional Chinese, English, Japanese, Korean, Spanish, French, Hindi and Arabic. The other eight are machine translations that no one has checked yet. With Use system setting, it shows Simplified Chinese when the first language in the Mac's list is Simplified or Traditional Chinese (for any region) and English for any other language; a language set for WayLook alone in macOS's Language & Region settings comes first in that list. The others are chosen in Settings. A few places still show Chinese in the other languages, such as task cards |
| How to get it | No installer yet. Build it from source, or ask Claude Code or Codex to build it with the README's commands. Either way needs Xcode 26 or later |
| Code | Open source, MIT License, https://github.com/xcodethink/WayLook |
| Data | Your code, conversations, and usage stay on your Mac. WayLook goes online by itself only to check for vulnerable dependencies (`npm audit` / `pnpm audit`) and to fetch a project's GitHub Actions results (`gh run list`) |
| Website | https://waylook.wayjet.io/en/, in 9 languages |

## Please say this, not that

| Please say | Please don't say | Why |
| --- | --- | --- |
| WayLook shows you what the AI is doing | WayLook writes your software | Claude Code or Codex writes the code |
| Even without reading code, you can see at a glance when the AI goes off track | Using it turns you into a developer | WayLook doesn't write code or teach coding |
| When the AI goes off track, you see it | It makes AI coding several times faster or more productive | No speed or productivity figure has been measured |
| The interface is in nine languages; eight are machine translations no one has checked yet | The translations are reviewed, or done by professional translators | Only the Simplified Chinese is the original |
| The pictures and videos are illustrations; the numbers are examples | Real screenshots, real data | The screens were redrawn to explain the idea |
| "Nine clicks on Yes added 58 modules" (on the website) and "5 features planned for 3 days became 63 in 19 days" (in the videos and the README) are made-up examples | Quoting those numbers as survey results | They aren't statistics |
| Nothing goes out until you press Send: WayLook drafts the message and opens the right window, and in most cases you send it yourself | Sends to the AI in one click | Only a new conversation started in Terminal begins with the message right away |
| There's no installer yet; you can build it from source | Just download it and go | There is no installer yet |
| Name Claude Code, Codex, and Grok in plain text | Use their logos, or call it a partnership or endorsement | WayLook isn't made or endorsed by Anthropic, OpenAI, or xAI |
| Leave out user numbers, downloads, and ratings | Any user count, download count, or rating | There are no such figures |

## Videos

| Video | Length | File |
| --- | --- | --- |
| English intro, 4K, H.264 (opens in most players and editors) | 1:31 | https://waylook-media.wayjet.io/intro-en-h264.22c7bedf.mp4 (about 62 MB) |
| English intro, 4K, HEVC (smaller; plays on Macs and newer devices) | 1:31 | https://waylook-media.wayjet.io/intro-en.4206cadc.mp4 (about 44 MB) |
| Chinese intro, 4K, H.264 | 1:28 | https://waylook-media.wayjet.io/intro-zh-h264.34b6e978.mp4 (about 61 MB) |
| Chinese intro, 4K, HEVC | 1:28 | https://waylook-media.wayjet.io/intro-zh.b9c9be0f.mp4 (about 43 MB) |

Short versions and feature clips, 1080p, H.264, same sound as the full film:

| Video | Length | File |
| --- | --- | --- |
| English short | 0:35 | https://waylook-media.wayjet.io/short-en-30s.77d09f3a.mp4 |
| English short | 0:18 | https://waylook-media.wayjet.io/short-en-15s.e02c9ffb.mp4 |
| Chinese short | 0:32 | https://waylook-media.wayjet.io/short-zh-30s.3063fd95.mp4 |
| Chinese short | 0:16 | https://waylook-media.wayjet.io/short-zh-15s.145ac6fe.mp4 |
| Clip: the plan was 5 features in 3 days; after clicking Yes all the way, 63 in 19 days (the numbers are examples) | English 0:08 · Chinese 0:07 | English https://waylook-media.wayjet.io/clip-en-problem.6808b02a.mp4 · Chinese https://waylook-media.wayjet.io/clip-zh-problem.09dc62ed.mp4 |
| Clip: whatever the AI is changing lights up on the map | 0:05 | English https://waylook-media.wayjet.io/clip-en-map.cb679aa0.mp4 · Chinese https://waylook-media.wayjet.io/clip-zh-map.4c188afb.mp4 |
| Clip: open the menu bar to see which AI is working and which is waiting for you | 0:05 | English https://waylook-media.wayjet.io/clip-en-menu.94685d37.mp4 · Chinese https://waylook-media.wayjet.io/clip-zh-menu.a5d735d2.mp4 |
| Clip: the AI wanders off to build an unplanned report, and it turns red right away | English 0:09 · Chinese 0:08 | English https://waylook-media.wayjet.io/clip-en-drift.3adc936b.mp4 · Chinese https://waylook-media.wayjet.io/clip-zh-drift.d2197044.mp4 |

- Subtitles are part of the picture, so the videos make sense with the sound off.
- Music: "256x Oversampling" by sdacfn, CC0 1.0 (no rights reserved), https://opengameart.org/content/256x-oversampling . CC0 does not require credit, but we give it anyway; please keep this line when you share the film. Captions and titles are set in Inter, Noto Sans SC, and JetBrains Mono, all under the SIL Open Font License 1.1.
- The app screens in the videos were redrawn to explain the idea. They are not real screenshots.
- The opening line, "AI keeps getting better at writing software," sets the scene; it is not what WayLook does. Please don't use that frame alone as a thumbnail, or viewers may think WayLook writes software for you.

## Images

All of them are illustrations; the features and numbers are only examples. English versions are under `https://waylook.wayjet.io/assets/en/` and Chinese versions under `https://waylook.wayjet.io/assets/`, with the same file names.

| File | What it shows |
| --- | --- |
| `board.webp` | The work board. At the top: jobs done, today's usage, and who is working. Below: a map of the software, with an unplanned points system marked in red |
| `plan.webp` | This version's list has five jobs. New ideas outside the plan sit in the parking lot below |
| `scope.webp` | The agreed route is sign-in, home, search, reports. The AI has veered off to build a points system that isn't in the plan, marked in red |
| `cost.webp` | A week of usage, split by day into code, documents, and discussion, with each project's share below |

Not language-specific:

| File | What it shows |
| --- | --- |
| https://waylook.wayjet.io/assets/full.webp | Left, the plan: five features, all finished. Right, after clicking Yes again and again: the same machine buried under more than sixty barely started modules |
| https://waylook.wayjet.io/assets/share.jpg | Share image, 1200×630 |
| https://waylook.wayjet.io/assets/icon-180.png | Icon, 180×180 |

## How you may use these materials

- You may use the text, videos, and images on this page free of charge in introductions, reviews, tutorials, and news. You may edit them and add your own commentary.
- Please keep notes such as "illustration" and "numbers are only examples," and don't present the illustrations as the real interface.
- Don't use them to promote another product, imply a partnership with or endorsement by WayLook, or resell them.
- You may use the WayLook name and icon to refer to WayLook. Please don't modify them or put them in the name of your own product.
- The code is licensed separately under the MIT License; see [LICENSE](LICENSE).

## Contact us

If you'd like other materials or have a question about the content, please ask in [Discussions](https://github.com/xcodethink/WayLook/discussions). Discussions are public, so please don't post personal contact details there.
