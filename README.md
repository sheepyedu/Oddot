<p align="center"><strong>English</strong>　·　<a href="README.zh-CN.md">简体中文</a></p>

<p align="center">
  <a href="docs/assets/en-cover.png"><img src="docs/assets/en-cover.png" alt="Oddot for Mac — Pick up where you left off. The Aizuri icon over an indigo landscape."></a>
</p>

<!-- DEMO_VIDEO_START -->
<p align="center"><strong>Oddot in action</strong>　·　0:45　·　720p30　·　Chinese on-screen text</p>

https://github.com/user-attachments/assets/486eb94e-c040-49df-b2c4-cbd6abea0b8c

<!-- DEMO_VIDEO_END -->

<p align="center">
  <strong>Ahead of the question.</strong><br>
  Oddot turns commitments from email, meetings and chats into to-dos. Check the source, choose what to share and hand the next step to an agent in Work.
</p>

<p align="center">
  <a href="https://github.com/sheepyedu/Oddot/releases/latest"><strong>Download for Mac</strong></a> ·
  <a href="#install-oddot"><strong>Install</strong></a> ·
  <a href="#why-oddot">Highlights</a> ·
  <a href="#across-your-devices">Devices</a> ·
  <a href="#interface-styles">Interface styles</a> ·
  <a href="#remote-work-voice-and-privacy-controls">Remote Work</a> ·
  <a href="#before-the-gallery-opens">In practice</a> ·
  <a href="#connectors">Connectors</a> ·
  <a href="#native-audio-and-video">Audio and video</a><br>
  <a href="#dreaming">Dreaming</a> ·
  <a href="#people-and-projects">People and projects</a> ·
  <a href="#to-dos-and-work">To-dos and Work</a> ·
  <a href="#daily-review-and-weekly-brief">Review</a> ·
  <a href="#local-first-and-privacy">Privacy</a> ·
  <a href="#build-from-source">Build</a> ·
  <a href="#e2e-sandbox">E2E sandbox</a>
</p>

> [!IMPORTANT]
> **The Mac app requires Apple silicon and macOS 26 or later.** For Home and Dreaming, install the Claude Code CLI if Settings includes **Model & API**. Otherwise install the Codex CLI and sign in. See [installation and model setup](#install-oddot) before connecting personal data.

## Why Oddot

| Your question | How Oddot helps |
| :--- | :--- |
| **What’s due soon?** | Oddot finds commitments in mail and conversations you’ve connected. It can notify you when a task is important or a deadline is close. |
| **What did we agree on?** | Search across mail, calendars, meeting notes and agent sessions, then go back to the records behind a decision. |
| **Was that a final decision?** | Follow a timestamped transcript back to the original audio and flag what still needs confirmation. |
| **Who worked on this last time?** | Dreaming checks for changes every two hours by default. Browse five memory categories or follow a person’s connections back to a project. |
| **What can I delegate?** | Preview a Work draft from a to-do and choose the evidence to include. Put two agents side by side so one can check the other’s work. |
| **What changed this week?** | Revisit activity by hour, completed tasks and daily notes. Use the weekly brief to see what moved forward and what still needs a reply. |

<p align="center">
  <a href="docs/assets/en-home.png"><img src="docs/assets/en-home.png" alt="Oddot Home in Aizuri light mode, with ink ridges, a vermilion sun and the chat field"></a>
</p>

*All screenshots on this page show Oddot for Mac in Aizuri light mode with simulated data. Click any screenshot to see it at full resolution.*

## Across your devices

Organize records on your Mac, follow up on your iPhone and capture a new idea on your watch. You can set up the phone and watch independently.

| Platform | What you can do | Get started |
| :--- | :--- | :--- |
| [Mac](macOS/) | Keep your local index and memory, run chats and Work, and control access for paired devices. | [Install, grant access and pair](macOS/RELEASE-0.10.md) |
| [iPhone](ios/) | Browse memories, chat, update to-dos and check on Work. Keep the Mac awake and online for live actions. | [Pair and sync](ios/RELEASE-1.03.md) |
| [Apple Watch](watchOS/) | Record a note or check off a task with Oddot Pulse. The watch and Mac sync through iCloud Drive on the same Apple Account. | [Recordings, tasks and widgets](watchOS/RELEASE-1.03.md) |
| [Relay](relay/) | Host your own relay to reach the Mac from outside your network. You can also allow a direct connection on your LAN. | [Deployment and push notifications](relay/RELEASE-1.03.md) |
| [Windows preview](windows/) | Run chat, memory, to-dos and Work on an x64 PC and pair an iPhone. Watch sync requires a Mac. | [Setup and platform differences (中文)](windows/README.md) |

Simulator builds run only in simulators. Physical devices require an Apple development team, signing and the appropriate capabilities. The relay queues notifications by default. Configure APNs separately for lock screen delivery.

### Interface styles

Oddot opens in **Aizuri (青摺)**, with warm paper, indigo ink and a vermilion sun. For luminous ribbons and frosted glass, choose **Flow (流光)** in **Settings → General → Interface Style**. The Dock icon changes with the style. You can set the appearance to light, dark or system independently.

<p align="center">
  <a href="docs/assets/en-styles.png"><img src="docs/assets/en-styles.png" width="640" alt="Interface Style in light mode with Aizuri selected and Flow alongside it"></a>
</p>

## Remote Work, voice and privacy controls

| Feature | Where to start |
| :--- | :--- |
| **Remote Work** | Add an SSH host in **Settings → Remote Servers**. Choose a host and project folder in Work chat or Terminal. Remote sessions cannot use the Mac’s local memory tools. Share progress through a group board. |
| **Remote conversations** | Set up [Remote Codex](macOS/Resources/Guides/codex-remote/en-human.md) separately. Choose the host’s `~/.codex` or a custom directory. Oddot syncs new conversation text and keeps remote references to attachments. |
| **WeCom** | [Authorize a bot](macOS/Resources/SourceGuides/wecom/en-human.md) from your phone. To-dos are selected initially. You can also allow calendars, scheduled meetings, document indexes and bot session metadata. Employee chat text stays in WeCom. |
| **Voice follow-ups** | Choose **Native Codex** or **Local Pulse** in **Settings → Voice**. Start a conversation in Home and interrupt playback to ask a follow-up. Local Pulse handles speech recognition and synthesis on the Mac. Your selected model still generates replies. |
| **Privacy filters and hooks** | Open **Connectors → Hook** to pair a trusted local filter that checks selected records before storage. You can also [test events and model input](docs/hooks.md). Tests are off by default and reset when the app quits. |

## Before the gallery opens

**“What’s left to check before the City Fragments show?”**

The printer’s email says signed proofs are due by noon on Wednesday. In a group chat, curator Yi Lin offered to measure the entrance panels. The calendar says to meet at the gallery at 4 PM. Oddot puts those records together and flags what’s holding up the print order. **The team still needs the inside width of both frames.** Take the matte proof along and you can check for glare under the gallery lights on the same trip.

<p align="center">
  <a href="docs/assets/en-chat.png"><img src="docs/assets/en-chat.png" alt="Aizuri light chat showing the print deadline, the gallery visit and the missing frame measurements"></a>
</p>

| Next step | Try asking |
| :--- | :--- |
| Check the evidence | “Which email gave us the deadline? Did Yi send the measurements or just offer to take them?” |
| Reconcile two records | “How far apart are the widths on the floor plan and in the site notes? Check whether both measurements start at the same edge.” |
| Schedule a follow-up | “Every weekday at 9 AM, list what’s waiting on a reply, starting with the earliest deadline.” |
| Divide the work | “Make a print list from the catalogue. Have a second agent count the files independently and flag discrepancies.” |

## Connectors

Choose one source under **Connectors → Available**. Read its connection guide and check the account, folder and permissions before syncing. For the exhibition, you could start with mail and calendar and add the design notes when you need to check a decision.

<p align="center">
  <a href="docs/assets/en-connectors.png"><img src="docs/assets/en-connectors.png" alt="Available connectors in Aizuri light mode, including Gmail, Notion, GitHub, Calendar and Zoom"></a>
</p>

| Category | Examples |
| :--- | :--- |
| Mail and planning | Gmail, IMAP, EML files, Calendar, Reminders |
| Notes and collaboration | Apple Notes, Notion, Feishu, WeCom, GitHub, Linear, Slack |
| Messages and meetings | Messages, WhatsApp, Oddot Pulse, Just Press Record, Zoom, Tencent Meeting |
| Local activity and archives | Browser history, app usage, X archive |
| Agent sessions | Codex, Remote Codex, Claude, Antigravity, Orca |
| Weather | Apple Weather via Shortcuts or a configured forecast source |

Available sources depend on your connector list and permissions. [Browse bilingual setup guides](connectors/CONNECTORS.md) · [See a reading log import example](macOS/Examples/reading-log.json)

In a full-access Mac Home chat, ask “Which acceptance codes just arrived in Feishu and WeChat?” The assistant can call `connector_sync` with `{}` for connected sources and last sync times, then `{"sources":["feishu","wechat"]}` to refresh up to eight selected sources. Poll with `job_id` while running and use `database_search` on the refreshed caches without waiting for Dreaming. A successful refresh may contain no new records. Results report paused, unauthorized, interactive-only and failed sources individually.

## Native audio and video

“Let’s try one matte print” leaves the rest of the print run undecided. Back at your Mac, find the line in a timestamped transcript and replay the few seconds around it before approving the order.

<p align="center">
  <a href="docs/assets/en-audio.png"><img src="docs/assets/en-audio.png" alt="Home voice call in Aizuri light mode, with a waveform and controls to mute, interrupt or end the call"></a>
</p>

- **Original audio and transcripts.** Connect [Just Press Record](macOS/Resources/Guides/just-press-record/en-human.md) or Oddot Pulse. With your permission, Oddot sends audio segments through your signed-in Codex account to Astra for processing. This requires audio access. The originals stay available locally for comparison.
- **Project memory.** With separate permission to read and update memory, the recording service can check names and projects, then add or revise memories from the transcript. Review the [scope of full memory access](#local-first-and-privacy) first.
- **Meeting recordings.** [Zoom](macOS/Resources/Guides/zoom/en-human.md) can supply exported chats, captions and recording details. [Tencent Meeting](macOS/Resources/Guides/tencent-meeting/en-human.md) uses local video files to identify meeting times and durations. Importing a recording doesn’t imply that the model has reviewed every frame.

## Dreaming

While you prepare for the show, Dreaming organizes records into a timeline. Open the overview to see the day’s key moments, questions waiting for an answer and the people and projects involved.

<p align="center">
  <a href="docs/assets/en-dreaming.png"><img src="docs/assets/en-dreaming.png" alt="Dreaming overview showing the printer’s email, a request for measurements and a gallery visit on one timeline"></a>
</p>

| Stage | What happens |
| :--- | :--- |
| **First pass** | Confirm which sources to include. Oddot indexes the available history you’ve authorized and highlights the last 30 days. |
| **Draft and verify** | Oddot extracts facts in batches, checks the underlying evidence, merges duplicates and updates details that have changed. |
| **Ongoing updates** | Dreaming checks for new or revised records every two hours by default. You can adjust the interval. After a long absence, Oddot prioritizes the last 48 hours, then works through the backlog. |
| **Evening review** | Oddot summarizes progress and open questions. Late arrivals can trigger a revision to an earlier daily brief. |

After First Dream, syncs wait for your scheduled pass (every two hours by default). If one source adds at least 1,000 new eligible records in a single sync, Oddot offers to organize them now. Choose Later to keep your schedule. You can also open **Dreaming** and choose **Run now**. Only First Dream makes memories and to-dos read-only. You can still browse, search and use Work. Incremental, daily and supplemental passes run in the background while you chat and edit.

### People and projects

Browse **People, Projects, Tasks, Knowledge and Life**. If you remember the curator’s name but forget the show title, start with Yi Lin in People. Follow the links to City Fragments to check who owns the entrance design and which tasks are still open.

<table>
<tr>
<td width="40%"><a href="docs/assets/en-people.png"><img src="docs/assets/en-people.png" alt="Network map centered on the user and five sample contacts"></a></td>
<td width="60%"><a href="docs/assets/en-projects.png"><img src="docs/assets/en-projects.png" alt="Project cards for City Fragments and Riverside zine, with members and progress"></a></td>
</tr>
<tr><td><strong>People</strong> · Pick up a thread from a name</td><td><strong>Projects</strong> · Check members, tasks and progress</td></tr>
</table>

In **Memory → People → Projects**, select two or three projects and click an overlap in the Venn diagram to see shared members. Someone can belong to a project directly or through a shared task. Each person counts once. Private and frozen memories are excluded from the comparison.

<details>
<summary>See all five categories in the memory overview</summary>

<p align="center">
  <a href="docs/assets/en-memory.png"><img src="docs/assets/en-memory.png" alt="Memory overview showing five categories, pinned records and search"></a>
</p>

</details>

On Mac, press **⌘F** for global search. Select a memory result to open the matching card in its category. Choose “Ask Oddot” to start a conversation. Use **⇧⌘F** to find text inside a chat or terminal.

## To-dos and Work

Open a to-do to check its timing, related people and sources. Cards matched by name alone stay out of the draft. A time mentioned in the text leaves the scheduled deadline unchanged.

**Click the paper plane to attach a to-do to your main chat draft.** Add instructions and review the draft before sending. With Full access in the Mac main chat, you can also ask about private tasks by keyword or reference (such as #P40) without attaching them.

Dreaming can keep a routine task extracted from a message or recording available to Work when it is explicitly classified as work and non-private. Confidential tasks, protected sources such as health and billing records, and existing private cards stay protected. Linking a card does not change another card’s access.

**Choose “Preview Work draft” from the ··· menu.** Private to-dos are excluded from Work. For other to-dos, start with the task itself. As you select linked tasks or source excerpts, the preview shows exactly what will be included. Confirm to open a new local Work chat with memory access off. Existing drafts and attachments stay in place. **Click Send in Work to submit the task.**

<table>
<tr>
<td width="59%"><a href="docs/assets/en-tasks.png"><img src="docs/assets/en-tasks.png" alt="Priority list showing the Wednesday print deadline and paper plane buttons"></a></td>
<td width="41%"><a href="docs/assets/en-handoff.png"><img src="docs/assets/en-handoff.png" alt="Work draft preview with linked tasks and source excerpts unchecked"></a></td>
</tr>
<tr><td><strong>To-dos</strong> · Find the proofs due Wednesday at noon</td><td><strong>Draft preview</strong> · Choose what to share</td></tr>
</table>

### Split-pane collaboration

Ask Codex to compare the layout with the floor plan while Claude Code independently checks the print files. The right pane counts **2 entrance panels, 4 posters and 12 wall labels, for 18 pieces in total**. The left pane flags the missing frame widths. You can confirm the count now and check the widths at the gallery.

<p align="center">
  <a href="docs/assets/en-work.png"><img src="docs/assets/en-work.png" alt="Codex checks the layout in the left Work pane while Claude Code counts 18 printed pieces on the right"></a>
</p>

- **Work side by side.** Switch between Chat, Terminal and Desktop. Drag a chat or terminal tab to the edge of another pane to split the view into two or three panes. Drag the dividers to resize them.
- **Coordinate and verify.** Ask Oddot in Home to create a group and assign members. Use its board to exchange progress and review results. Only post material you want the group to see.
- **Set access per session.** Choose **Work**, **Work & life**, **Selected connectors** or **Off** for local memory. File and terminal permissions are separate. Work also supports a configured local DeepSeek Harness (DSH) client.

## Daily review and weekly brief

The Review heatmap shows how many records arrived from each source by hour. You can’t infer hours worked from those counts. Read the heatmap alongside completed tasks and daily notes to see which decisions you made and whose reply you still need.

<table>
<tr>
<td width="59%"><a href="docs/assets/en-review.png"><img src="docs/assets/en-review.png" alt="Hourly activity counts for six sources across a full day"></a></td>
<td width="41%"><a href="docs/assets/en-brief.png"><img src="docs/assets/en-brief.png" alt="Weekly report on City Fragments with the proof deadline and three checks"></a></td>
</tr>
<tr><td><strong>Daily review</strong> · Activity across 24 hours</td><td><strong>Weekly brief</strong> · Progress, deadlines and next steps</td></tr>
</table>

With automatic reviews enabled, daily briefs are scheduled for 10 PM and weekly reports for Sunday at 10 PM. Keep the Mac awake, Oddot running and the model available for on-time generation. You can revisit past reports on the Mac.

## Local-first and privacy

**Oddot stores memory, indexes and reports on your Mac.** When you enable models, device sync or collaboration, check which parts of a task can leave the computer.

- **Connectors and filters.** Select accounts, folders or records per source. A paired local filter can read the original records before storage. Model input hooks cover supported text paths. Images, direct file reads and live audio take separate paths.
- **Models and recordings.** Your chosen model may receive task context. Get consent before recording. Full memory access for the recording service includes private and frozen memories. Relevant excerpts may go to the model with audio. Revoke this permission in Connectors.
- **Work.** Work’s memory tools exclude private and frozen cards. Text you paste, source excerpts you select and files you provide directly can still reach that session.
- **Paired devices.** Revoke an iPhone pairing from the Mac. An offline phone may retain cached data temporarily. The watch syncs separately via iCloud Drive and excludes private to-dos by default.

## Install Oddot

[Download Oddot 0.10 for Mac (build 4)](https://github.com/sheepyedu/Oddot/releases/tag/v0.10) · [Codex](https://github.com/sheepyedu/Oddot/releases/download/v0.10/Oddot-0.10-4-codex-macOS-arm64-notarized.zip) · [DeepSeek](https://github.com/sheepyedu/Oddot/releases/download/v0.10/Oddot-0.10-4-deepseek-macOS-arm64-notarized.zip)

Both archives are signed with Developer ID and notarized by Apple. Keep the app name, location and data folder when updating. macOS may ask for permission again on the first upgrade from an ad hoc build.

Get the source from the [Oddot repository](https://github.com/sheepyedu/Oddot) and [build it locally](#build-from-source). If you already have an app archive, follow the [Mac installation notes](macOS/RELEASE-0.10.md) to verify its origin, SHA-256 checksum and signature. Local Debug builds use ad hoc signing.

If you already use Oddot, save your drafts, let work and sync finish, pause scheduled jobs and quit the app. Back up the entire data folder before replacing anything. See the [backup and rollback checklist (中文)](docs/UPGRADE.zh-CN.md).

1. **Install Oddot.** Extract the archive and move `Oddot.app` to `~/Applications`. If you want both configurations, follow the instructions below before moving either app.
2. **Set up Home.** [Choose the Home model](#choose-the-home-model) and send a short message without personal data to verify the connection. If you restored an existing profile, check your memories, chats and Work history before re-enabling permissions, schedules and device pairings.
3. **Start Dreaming.** Add and sync a familiar source in **Connectors → Available**. Review the records. The first pass requires **Full access** in Home and can send excerpts to your chosen model. Confirm the sources when you’re ready.

To keep both configurations, extract the archives into separate folders. Both contain `Oddot.app`. Rename the DeepSeek app to `Oddot DeepSeek.app` in Finder before moving them into `~/Applications`. Keep the `.app` extension and decline any prompt to replace the other app. Each configuration has its own data and permissions. Copies of the same configuration share a profile.

### Choose the Home model

- **Settings → Model & API is available.** Install the Claude Code CLI (`claude`). Choose **Add profile** or **Import local** to read a profile from DSH, Claude Code, Codex or environment variables. Verify the provider’s endpoint and model, enter the API key if needed and choose the matching protocol (Anthropic Messages, OpenAI Responses or OpenAI Chat Completions). **Test connection** sends a short request that may incur charges. Save and activate the profile. Keys are stored in Keychain. Home stays on the selected model until you change it here. Work can use a different model.
- **Settings has no Model & API tab.** Install the Codex CLI (`codex`), sign in and check that your account can access your chosen model. Audio features may require separate permissions.

If you use both configurations, pair each one separately with your iPhone. Match the last eight hex digits in the invitation name to the first four bytes of the displayed fingerprint. The current Watch app reads to-dos from the default iCloud folder only. The separate channel is off by default and requires a compatible Watch client.

## Build from source

Use an Apple silicon Mac running macOS 26 or later, full Xcode with the macOS 26 SDK, Homebrew and Git. The build bundles a standalone Python 3.12 runtime using the checked-in lockfile.

```sh
git clone https://github.com/sheepyedu/Oddot.git
cd Oddot
brew install uv zstd
(cd connectors && uv sync --locked --python 3.12 --managed-python)
CONFIGURATION=Debug ./macOS/build.sh
```

For development, the default Codex build goes to `macOS/.build/Derived/Build/Products/Debug/Oddot.app`. Use `ODDOT_EDITION=deepseek CONFIGURATION=Debug ./macOS/build.sh` for Model & API settings. Keep development builds separate from installed releases.

Release packaging requires the matching Developer ID Application identity and a notarytool Keychain profile. Maintainers can run `ODDOT_NOTARY_PROFILE=Oddot-Notary bash macOS/Tools/build-editions.sh` to create both notarized ZIPs and checksums under `dist/`.

<details>
<summary><strong>Run offline checks and explore the source</strong></summary>

Every pull request, merge queue entry and push to `main` runs [Oddot / quick](.github/workflows/quick.yml) on Linux. It checks Swift syntax, compiles the two edition selectors against real and mismatched catalogs, builds the Windows UI and runs offline Windows, connector, guide, remote and relay tests. Use a clean checkout with Swift 6, Node 24 and the locked Python environment above.

```sh
(cd windows && npm ci --ignore-scripts --no-audit --no-fund)
./ci/quick.sh
```

For non-draft PRs that touch Apple code, editions or CI, [Oddot / native](ci/native.sh) follows a successful quick check on a Mac. It type-checks both production apps and tests the native connector helpers, update verification, filters, styles and the mobile core. Run `./ci/native.sh` on a Mac or select **Oddot PR checks → Run workflow** for both jobs. **Oddot full checks → Run workflow** lets you run one suite or all four before release.

New Swift files and connector tests under `connectors/tests/test_*.py` are discovered automatically. Put fast, offline Windows regressions in the test files listed in `ci/quick.sh` or add a new test file to that list. Keep tests requiring credentials, real devices or live model calls out of PR jobs.

After preparing the Python dependencies above, run `./check` at the repository root. It runs the Python and Swift suites by default. Combine suites as needed, or run `./check all` for [all four check groups](.github/workflows/checks.yml).

Run `bash macOS/Tools/check-core.sh` to compile once per edition for the connector, correction and legacy data checks, including three time zones. The default run also covers Dreaming 2.0 and recovery on Codex. Each suite uses a separate process and disposable directory. For the three shared suites only, run `ONLY_EDITION=CODEX bash macOS/Tools/check-core.sh focused` (or set `DEEPSEEK`). Individual scripts remain available. Both clients exercise the same source states from `ci/connector-cases.json` against their respective account, timeline and permission implementations.

| Command | Coverage |
| :--- | :--- |
| `./check python` | Connectors, write retries, setup guides, remote protocol and mobile relay. |
| `./check swift` | Both connector lists, styles, model providers, profile and Watch isolation, update signatures, native sources, linked tasks, recovery, Dreaming, filters and the mobile gateway. |
| `./check gui` | Conversation search, first-use tour and reopening a to-do across processes. Requires a logged-in macOS desktop. |
| `./check build` | Both Debug apps, signatures, embedded runtime dependencies, simultaneous MCP sessions, remote collaboration, media, voice and Watch. |

| Area | Entry points |
| :--- | :--- |
| Native app | [SwiftUI window](macOS/Oddot/OddotApp.swift) · [App state](macOS/Oddot/OddotStore.swift) · [Interface styles](macOS/Oddot/StyleSettingsView.swift) |
| Dreaming | [Scheduler](macOS/Oddot/DreamSchedule2.swift) · [First-pass index](macOS/Oddot/FirstDreamIndex.swift) · [Incremental index](macOS/Oddot/DreamDeltaIndex.swift) |
| Agent tools | [MCP](macOS/Oddot/OddotMCP.swift) · [Memory tools](macOS/Oddot/MemoryTools.swift) · [Work permissions](macOS/Oddot/WorkMemory.swift) |
| Sources | [Python adapters](connectors/oddot_connectors/) · [Additional sources](macOS/Resources/OddotID/connector_sources.py) · [Directory service](macOS/Tools/Exchange/) |
| Remote access and privacy | [Remote runtime](macOS/Resources/OddotRemote/) · [Hook registry](macOS/Oddot/OddotHooks.swift) · [Storage filter](connectors/oddot_connectors/filter_gate.py) |

</details>

## E2E sandbox

The [E2E sandbox](e2e-sandbox/README.md) runs the real SwiftUI app with its own bundle identifier, synthetic profiles, virtual permissions and local simulators. From the repository root, open a sample workspace with everyday activity.

```sh
cd e2e-sandbox
export ODDOT_SANDBOX_SIGNING=adhoc
./sandbox build
./sandbox open --world demo --preset daily-rich
```

Scenarios cover Dreaming, chat, duplex voice, connector privacy and remote collaboration. Production builds exclude the sandbox controls.

## License

Oddot is available under the [MIT License](LICENSE). Bundled third-party software retains its own licenses. See [third-party notices](THIRD_PARTY_NOTICES.md).

[Oddot on GitHub](https://github.com/sheepyedu/Oddot) · [Mac release notes](macOS/RELEASE-0.10.md) · [Upgrade checklist (中文)](docs/UPGRADE.zh-CN.md) · [简体中文](README.zh-CN.md)
