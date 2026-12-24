# Brioche

![Brioche: AI usage at a glance](docs/banner.png)

<table>
  <tr>
    <td width="56%"><img src="docs/screenshots/island.gif" alt="The island grows out of the notch on a click and goes back in on the next."></td>
    <td width="44%"><img src="docs/screenshots/pet.gif" alt="The pixel cat climbing the wall of its column."></td>
  </tr>
</table>

[Watch the 30-second film](docs/brioche-promo.mp4) (MP4, no sound, sample data).

Brioche is a macOS app in your notch or menu bar for AI coding usage: Claude, Codex, Antigravity, Grok and Mistral limits, local CLI cost accounting, and the agent sessions that need you.
This README is a map. Each section says what it covers and points to the next one.

> Brioche was called Omelette until 4.0. An installed copy updates itself and keeps
> everything, and the `omelette` command still works.

## Contents

- [Screenshots](#screenshots)
- [What it shows](#what-it-shows)
- [Island](#island)
- [Pet](#pet)
- [Agents at a glance](#agents-at-a-glance)
- [Command line and MCP](#command-line-and-mcp)
- [Dashboard](#dashboard)
- [Notifications](#notifications)
- [Widgets and floating window](#widgets-and-floating-window)
- [Keep awake with the lid closed](#keep-awake-with-the-lid-closed)
- [Settings](#settings)
- [How it works](#how-it-works)
- [Requirements](#requirements)
- [Install](#install)
- [Build from source](#build-from-source)
- [Disclaimer](#disclaimer)
- [License](#license)

## Screenshots

The island and the dashboard, one shot of each below. More of both live in the two
disclosures underneath; the provider shots there are from before the island.

<table>
  <tr>
    <td width="36%"><img src="docs/screenshots/island-all.png" alt="The island: four providers with their rings, agents, today's cost, keep awake and the pixel cat in its column. Project names are blurred."></td>
    <td width="64%"><img src="docs/screenshots/dashboard-overview-claude.png" alt="Dashboard Overview for Claude: concentric rings per window with reset times, today's CLI cost by model, Tokens today against cost"></td>
  </tr>
  <tr>
    <td>The island, All page. A click on a ring opens that provider.</td>
    <td>Dashboard Overview. Tokens today: input, output (with thinking), cache read, cache write, and dollars per category.</td>
  </tr>
</table>

<details>
<summary><b>Before the island</b>: one page per provider, last-known numbers when one is closed</summary>
<br>
<table>
  <tr>
    <td><img src="docs/screenshots/popover-claude.png" alt="Claude tab: session ring, weekly limits per model, live agents"></td>
    <td><img src="docs/screenshots/popover-codex.png" alt="Codex tab: weekly window, seven-day cost"></td>
    <td><img src="docs/screenshots/popover-antigravity-last-known.png" alt="Antigravity tab while the app is closed: Not running chip, last known values with their time"></td>
    <td><img src="docs/screenshots/popover-grok.png" alt="Grok tab: credits window, seven-day cost"></td>
  </tr>
  <tr>
    <td>Claude</td><td>Codex</td><td>Antigravity, closed: last known values, dimmed</td><td>Grok</td>
  </tr>
</table>
</details>

<details>
<summary><b>More of the dashboard</b>: overview per provider, history in dollars or tokens, quota history, calendar, agents, insights</summary>
<br>
<table>
  <tr>
    <td><img src="docs/screenshots/dashboard-overview-codex.png" alt="Overview for Codex"></td>
    <td><img src="docs/screenshots/dashboard-overview-grok.png" alt="Overview for Grok"></td>
  </tr>
  <tr><td>Overview, Codex</td><td>Overview, Grok</td></tr>
  <tr>
    <td><img src="docs/screenshots/dashboard-overview-antigravity.png" alt="Overview for Antigravity while it is closed: last known values, burn rate paused"></td>
    <td><img src="docs/screenshots/dashboard-history-tokens.png" alt="History in Tokens mode: stacked bars by type with tooltips, the chats under them"></td>
  </tr>
  <tr><td>Overview, Antigravity closed: last known values</td><td>History, Tokens mode</td></tr>
  <tr>
    <td><img src="docs/screenshots/dashboard-history-cost.png" alt="History in Cost mode: cost per day and the chats, with the API-equivalent note"></td>
    <td><img src="docs/screenshots/dashboard-quota-history-antigravity.png" alt="Quota history for Antigravity: every window as a line, daily peaks"></td>
  </tr>
  <tr><td>History, Cost mode</td><td>Quota history for a provider without a token log</td></tr>
  <tr>
    <td><img src="docs/screenshots/dashboard-history-chat.png" alt="History, an open chat: where the money went by type, by model, by day, and its sub-agents"></td>
    <td><img src="docs/screenshots/dashboard-agents.png" alt="Agents tab: the Sessions figure and the live sessions with Allow / Deny, full width"></td>
  </tr>
  <tr><td>History: an open chat</td><td>Agents: live sessions</td></tr>
  <tr>
    <td colspan="2"><img src="docs/screenshots/dashboard-insights.png" alt="Insights: the current session window by model and project, this week vs last, days at limit, daily average, biggest day, most-used model"></td>
  </tr>
  <tr><td colspan="2">Insights: what filled the current session window, ranked by project</td></tr>
</table>
</details>

Next: [What it shows](#what-it-shows).

## What it shows

If you use Claude Code, Codex, Antigravity, Grok or Mistral's vibe, this is the
one place that shows where you stand across all of them, so a rate limit
never catches you mid-task.

| Provider | What you see |
|---|---|
| **Claude** | 5-hour session and weekly limits per model, decoded dynamically so a new model appears without an update; extra usage credits; Enterprise spend limits; Cloud session credits: shown as dollars, drives the menu bar only when it is all the account has |
| **Codex (OpenAI)** | session and weekly limits from the local Codex CLI; local dollar cost accounting from its session logs, now including compaction calls and sessions moved to `~/.codex/archived_sessions` |
| **Antigravity** | Antigravity's model-pool quotas, the path for personal Google accounts; per-model limits such as Gemini 4 Argon get their own row; from version 2.34 of the app on, and whenever it is closed or not answering, read through the `agy` CLI, which you install and sign in to once |
| **Grok (xAI)** | billing-period credit usage from the local Grok CLI, falling back to grok.com web billing when the CLI is unavailable |
| **Mistral** | the plan's Vibe and API allowances from Mistral's billing API: percent used, dollars of the monthly allowance (Mistral's own count) and the reset date, read with the API key the `vibe` CLI keeps; local dollar cost (always API-equivalent, never added to the allowance), tokens and chats from the `vibe` CLI's session logs in `~/.vibe/logs` |

- Costs come from local logs at models.dev list prices, never invented
  numbers. They are always API-equivalent, never your subscription bill
- In Claude Code's logs, a sub-agent's spend is attributed to the project
  that launched it
- **Last known numbers.** A provider that's closed or signed out keeps its
  last good reading, dimmed and dated ("Last known 14:05" on its tile), on every
  surface (island, dashboard, menu bar, widgets). Its "Last 7 days" in
  dollars stays current, from the local logs; on an account without limit
  windows the dollars are last known too. A window that Claude Code's status
  line fed within the hour, and that has not reset since, is current and
  shown so beside the provider's state. A **Forget last known** link on
  that provider in Settings → Providers clears it on demand
- **Pay-as-you-go mode.** Accounts without rate windows get a "$ spent"
  pill and an optional weekly budget with percentage bars and alerts
- **Accessibility.** VoiceOver reads the tiles, the chats and the charts with
  their days, and finds every page and card by its heading; the keyboard's
  focus has a ring you can see in light and in dark. Reduce Motion stills the
  animations, and Differentiate Without Colour gives the quota chart's lines
  patterns and the quota calendar marks

Next: [Island](#island).

## Island

Click the notch. Brioche opens as an island that grows out of it, with every
provider in a two-column grid. Click a tile for that provider's page. A display
without a notch (an external one, a MacBook with the lid closed) has a black
pill in the middle of its menu bar that opens the same island there. One
narrower than 1280 pt, or whose menu bar hides, has no pill: open Brioche from
the notch or pill on another display, or from the menu bar icon (Show in menu
bar, below), which opens it as a panel under the icon.

- **Open and close**: a click on the notch, or on the pill, opens it. A click on the notch strip
  of the open island, a click outside it, or Esc at All closes it. Hovering the
  notch or a pill nudges it down a little and never opens it
- **From the keyboard**: Settings → General → **Open Brioche from the
  keyboard**, off by default. **⌃⌥⌘Space** then opens the island from any app,
  on the display with the pointer, and closes it
- **Menu bar icon**: Settings → Menu bar → **Show in menu bar**. Off by default
  while a display shows the island, so the icon is not there until you turn it
  on; click the island at the top of the screen instead, or open Brioche again.
  With no display showing it (every menu bar hidden, or only displays under
  1280 pt) the icon is always shown
- **No pill**: Settings → General → **Island on displays without a notch**, on
  by default. Off, a display without a notch has no pill: the menu bar icon
  opens the panel there, as before 4.1. With a MacBook's notch on screen, turn
  on Show in menu bar to get the icon. macOS keeps menu bar icons clear of a
  real notch and not of the pill: with many icons, the ones that reach the
  pill are under it and cannot be clicked until the switch is off
- **Navigation**: a provider's page has **‹ All** and the provider logos beside
  the notch. Esc, ‹ All, ⌘0 or a two-finger swipe right go back. **⌘0** is All
  and **⌘1–⌘9** are the providers in display order. With one provider on, its
  page is home
- **Ears**: with the island closed, the notch and every display's pill grow an
  ear when something needs you: a waiting agent, a signed-out Claude, a limit
  at your final warning (95% unless you change it in Settings →
  Notifications), and ☾ for keep awake while the menu bar icon is hidden. A click on
  an ear does what it shows, on that display: the one waiting agent comes
  forward; otherwise the island opens there on the agents list, that provider
  or keep awake. A display in a full-screen space, or whose menu bar is set to
  hide, has no pill and no ears. Settings → Pet turns them off

- **Tiles on All lead with the 5-hour session window**, the number people
  open the island to check, with the weekly window on the line below. A window
  that is used up says when it is back
- **The cost tile shows today's spend first**, with the 7-day total and the
  per-provider split underneath
- **Spend-limit and extra-usage providers show both dollar amounts under the
  ring** ("$431 of $1,500"), not a bare percentage
- **The agents list gives way to the screen**: two rows on a small display,
  five on a large one, the rest scrolls inside the list, so the limits, keep
  awake and the footer fit whenever the display has room for two agent rows
- **Footer**: Dashboard, floating window, Settings and Quit. On a provider's
  page, Dashboard opens on that provider when the Dashboard has a page for
  it. ⌘R refreshes; the version and the
  update check live in Settings → General
- **Keep awake with the lid closed**: a block above the footer, on a Mac with a
  built-in display or a battery, see
  [Keep awake with the lid closed](#keep-awake-with-the-lid-closed)

Next: [Pet](#pet).

## Pet

A pixel pet stands in the island's left column, beside your limits. Cat, duck,
dog or raccoon, three colourways each. Pick one in Settings → Pet or in the
welcome tour.

- **It reacts**: a waiting agent, a signed-out Claude, a limit at your final
  warning, keep awake at night, agents working. A line under it says which
- **A click** does what the line says: jump to the waiting agent, sign in, open
  the provider near its limit, show keep awake. Otherwise it pats the pet
- **It moves only while the island is open** and Reduce Motion is off
- **Off or smaller**: Settings → Pet → **Show the pet**. The column is also
  dropped on a display narrower than 1420 pt

Next: [Agents at a glance](#agents-at-a-glance).

## Agents at a glance

The island doubles as a control panel for the Claude Code and Codex
sessions you already have running.

- **Live sessions**: every session, grouped *Needs you / Working / Done /
  Idle*, with the project, the chat's own name when it has one (yours, or
  the one the CLI made up) and what it's doing. The longest wait is on top, and
  no row moves up or shrinks while the pointer is over the list
- **Project names**: *Rename project…* in a live row's context menu gives the
  project a name of your own, up to 40 characters; Settings → General → Project
  names → **Add…** does it for any folder. Brioche, its notifications,
  `brioche status --json` and the MCP server use it for every chat started in
  that folder, wherever the agent goes from there. A folder inside it is a
  project of its own. The folder is not touched and stays in the tooltip; an
  empty name takes yours back. Claude Code files the chats of two folders
  together when their paths differ only in characters other than the letters
  A to Z, in either case, and the digits (`a b` and `a-b`, or two names of one
  length in another script): a name given to one of them shows for both, and two
  different names show for neither
- **A name hides nothing**: the folder can still show in a row's or a banner's
  command and file path, on a locked screen too, in a chat's own title and in
  the rows of chats started in a folder inside it. In `status.json` the value of
  `project` is then your word, and no key says so
- **What ended a turn** (Claude Code): a row says "Usage limit · back 14:00"
  ("back since 14:00" once that hour has passed), "Stopped: server error" or
  "Interrupted" instead of staying *Working*, and "Waiting for 2 background
  agents" while agents it started still run. Needs Claude Code 2.1.78 for
  errors and limits, 2.1.145 for the agents, 2.1.234 for a limit that is back
  and a turn that goes on after it, 2.1.335 for interrupts. Kept in memory
  only: after a relaunch of Brioche the row comes back without it
- **CPU and memory per agent**: what each agent running in a terminal
  costs the Mac, its tools' builds and tests included. The island adds
  "212% · 3.4 GB" to a row from 50% of one core or 4 GB up, but not to a row that
  needs you; the Agents tab shows both for every such session. 100% is one
  core, as in Activity Monitor, or the whole Mac (Settings → Menu bar →
  Agents). A session in an IDE panel shows nothing
- **Needs you** covers four things: a permission request, a question
  (`AskUserQuestion`), a plan waiting for approval, or a usage limit that reset
  while the Mac slept, when Claude Code waits for Enter. The first three show
  the real text (the question's options, the plan's opening lines), one click
  away
- **Allow / Deny** from the notification and from the session's row, when
  its terminal isn't in front. The row shows the first three lines of what
  will run, with the agent's own description in quotes, and says when a
  command runs outside the sandbox or in the background. Held for two minutes,
  with the time left beside the buttons, then released untouched to the
  terminal if you don't answer; when the terminal is already in front, the CLI
  just asks there. Right after a request appears, or a row above it comes,
  goes or changes height, the row's two buttons wait half a second, so a click
  meant for what stood there a moment ago answers nothing (scrolling the list
  and the banner's own buttons are not covered)
- **Allow / Deny from the keyboard**: Settings → Integrations → **Answer
  requests from the keyboard**, off by default. **⌃⌥⌘↩** allows and **⌃⌥⌘⌫**
  denies the one request that waits, from any app but the agent's own terminal;
  a line under the notch says what was answered. With several waiting, either
  key opens the island and answers nothing. In the half second after an agent
  begins to wait, or one of several stops, nothing is answered and Brioche says
  so; while the screen is locked the keys do nothing. macOS asks for no
  permission. The keys are Brioche's only while it holds a request: another app
  that uses one of the combinations does not get it meanwhile. One that has
  reserved it for itself keeps it, and Settings says so beside the switch
- **Hooks for both CLIs**: Claude Code hooks in `~/.claude/settings.json` (for
  eight events, nine from Claude Code 2.1.78 on, ten from 2.1.335 on), hooks for
  seven Codex events in `~/.codex/hooks.json`,
  installed with one click (to see the exact text first, right-click the row in
  Settings → Integrations and choose **Copy what will be written**).
  Codex refuses a hook until you trust it once with `/hooks` inside Codex;
  Settings → Integrations says when that's still outstanding. It offers
  **Update** when your Claude Code knows more events than it was given, or
  fewer, and names an older second copy that keeps some of them off. That goes
  by the copies Brioche can find (the command and the Claude app's own; it asks
  your login shell for the command only when none of the usual folders has it
  and the answer could change which hooks you get), not by an editor
  extension's
- **Jump to the tab**: clicking a row brings its terminal back. Terminal and
  iTerm2 select the exact tab; tmux brings the attached client's window
  forward and selects the session, window and pane; cmux selects the exact
  workspace and surface over its own socket once you let it
  ([Requirements](#requirements)), and only comes to the front until then;
  Ghostty, Warp, kitty, Alacritty, WezTerm, VS Code, VS Code Insiders, Cursor
  and Windsurf all come to the front. When the terminal is gone or isn't known,
  the project folder opens in Finder and the row says so. When cmux comes
  forward without selecting the tab, the island's row says it once per launch
  (a row in the Dashboard says it each time), and its tooltip after that

Finished chats live in the dashboard's [History tab](#dashboard); the
Agents tab shows the same live rows full width.

Next: [Command line and MCP](#command-line-and-mcp).

## Command line and MCP

A tiny `brioche` tool ships inside the app, for the terminal and for your
agents. `omelette` is the same tool under its old name, so anything set up
before the rename keeps working: hooks, status line and MCP entries stay as
they are. To move an entry to the new name, press Disable, then Enable in
Settings → Integrations; an agent then calls its tools `mcp__brioche__*`.

Another tool, the [Brioche package manager](https://github.com/brioche-dev/brioche),
also installs a `brioche` command. Brioche never overwrites a file at its own
`bin/brioche`. If you have both and put the PATH line first, `brioche` runs this
app's tool: put the folder last instead
(`export PATH="$PATH:$HOME/Library/Application Support/UsageTracker/bin"`), and
use `omelette` for this one.

| Command | What it prints |
|---|---|
| `brioche status` | every provider's windows with exact reset times, today's and this week's cost, what your agents are doing |
| `brioche status --json` | the same snapshot as JSON, including each provider's recent chats |
| `brioche statusline [--provider ID] [--no-color]` | one line for a status bar (default: claude) |
| `brioche mcp` | a read-only MCP server on stdio |
| `brioche --version` / `--help` | version and usage |

`brioche statusline` installs with one click from Settings → Integrations →
Claude Code:
`Fable 5.1 [######----] 55% · cache 47m · ◐ 42% · resets in 1h 10m · ≈$4.20 today · ⚑ 1`,
where `cache 47m` is how long the chat's prompt cache stays warm and
`cache cold` (red) means the next turn writes it again (after updating, switch
the status line off and on again in Settings → Integrations → Claude Code if
the timer does not show up), and where `≈` marks
API-equivalent dollars (`brioche status` writes "(API-equivalent)").
Or add it yourself to `~/.claude/settings.json` (Claude Code runs the command
through a shell, so `$HOME` expands):

```json
{
  "statusLine": {
    "type": "command",
    "command": "\"$HOME/Library/Application Support/UsageTracker/bin/brioche\" statusline",
    "refreshInterval": 60
  }
}
```

`refreshInterval` re-runs the command on a timer as well as on Claude Code's
own events, so the countdown keeps ticking while the chat is idle. The
one-click install writes it too.

`brioche mcp` answers three tools from `status.json`. It writes nothing and
itself sends nothing off your Mac; the agent that asks receives what the file
holds, each agent's project, chat name and activity line included, and passes
it on to its own model like anything else it reads.

| Tool | Arguments | Returns |
|---|---|---|
| `get_usage` | none | every provider's windows, resets and costs |
| `get_agents` | none | which agents are working or waiting on you, the chat's own name when it has one (`title`), what ended its last turn when that was no ordinary finish (`reason`, `error`), and each terminal session's CPU (`cpuPercent`, per core) and memory (`memoryBytes`) |
| `get_sessions` | `provider` (`claude`, `codex` or `mistral`, optional), `limit` (1-15, default 10) | the recent chats: title, project, last active, turns, tokens, cost, sub-agent count, and each chat's share of the current limit windows (`sessionShare`, `weekShare`) or of the budget or spend limit (`budgetShare`) |

- One-click install for Claude Code (adds `brioche` to `~/.claude.json`)
  and Codex (adds an `[mcp_servers.brioche]` table to
  `~/.codex/config.toml`) from that same Settings section
- Or add it by hand:
  ```bash
  claude mcp add brioche -- "$HOME/Library/Application Support/UsageTracker/bin/brioche" mcp
  ```
  or, in `~/.codex/config.toml`:
  ```toml
  [mcp_servers.brioche]
  command = "/Users/you/Library/Application Support/UsageTracker/bin/brioche"  # full path, no $HOME
  args = ["mcp"]
  ```
- What an agent does with `get_usage`: before a long task it asks and waits
  for the reset, or picks a cheaper model. `get_sessions` is for a person
  checking what an agent has been doing and spending

Next: [Dashboard](#dashboard).

## Dashboard

A separate window, per provider, built from the same local logs. Opens from
the island footer or ⌘D; ⌘1–⌘5 switch its tabs, in the sidebar's order.

- **Overview**: every window of the provider as concentric rings; hovering
  or focusing a legend row magnifies its ring and puts its figure in the
  centre. The CLI card shows today's spend by model, the last 7 days, the
  month so far against the same days of the month before, and the last three
  months, and links to History; a spend-limit provider shows both dollar
  amounts
- **Tokens today**: input, output, cache read and cache write as bars
  against their cost, with thinking called out under output
- **History**: one controls row — provider, **Chart** or **Calendar**,
  range up to a year. The chart is Cost or Tokens per day with tooltips;
  the calendar is the GitHub-style year of squares (the former Activity
  tab). Under it, your chats: title, project, tokens and cost, expandable
  to the input/output/cache split, the sub-agents it launched and what each
  model cost. "Show all" reveals every chat with a Recent / Cost sort. A
  provider without a token log (Antigravity) gets a line chart of its
  windows instead. Claude Code deletes local transcripts after 30 days by
  default, so a fresh install can show less than a year — see
  [How it works](#how-it-works)
- **Insights**: days at limit in the last 7 days for every provider, this
  week vs last, the 30-day daily average, the biggest day, the most-used
  model today, and what filled the current session window by project. For
  Claude and Codex, where the tokens went in the last 30 days: the share of
  their API-list-price cost that went to sub-agents, to rebuilding the cache
  after a break (Codex's logs do not show it) and to re-reading context
  above 200k tokens. A quota-only provider has none of these and shows its
  average daily peak, quota used per day and busiest day and hour
- **Limits**: Claude and Codex. What filled a session or weekly window, by
  chat or project, in percent points with their dollars; use from
  claude.ai, the desktop app or another machine is Outside this Mac. Pick
  the current window or a past one from the last 31 days; a timeline shows
  each half hour by project; a chat opens into its stretches between
  compactions and cold starts (the cache rebuilt after a break; Codex's
  logs do not show one), with what each cold start cost; a chat run
  in a git worktree counts under the repository once Brioche has seen a
  session there. The first card prices
  one percent in dollars and tokens and says when a percent buys less than
  in recent weeks. A pay-as-you-go account sees its last 7 days of spend
  (on Claude, against the weekly budget when one is set), a spend-limit
  account its month against the limit
- **Agents tab**: how many agents finished and the Live card (the same rows as
  the island, full width), with a link to History's chats
- The sidebar footer says when the numbers were last updated, with a status
  dot
- Every dollar figure here is the API-equivalent cost of your CLI usage,
  not what your subscription bills, except on a pay-as-you-go account,
  where it's the real bill

Next: [Notifications](#notifications).

## Notifications

- **Threshold alerts** at 80% and 95% used (configurable), with quiet-hours
  support. The final warning is also where the ears, the pet and the menu bar's
  pulse start. With "Count down remaining" on, an alert says what is left
- **Timing alerts**, while threshold alerts are on: "burning fast" (a session
  window that would hit its limit before it resets), "running out before it
  resets" (a weekly limit at least a day old and half used that would end more
  than 12 hours early at its average pace), "resets in 12m", and "is back" once
  a limit you ran out of can be used again, with what is still at its limit and
  until when. A week for one model alone gets no banner of its own: it is named
  among what is still at its limit. Off by default: a weekly limit that resets
  within a day with more than half of it unused
- **Provider problems**: one notification when a provider is still signed out
  or can't be read after three refreshes in a row and at least six minutes,
  because its limits are not being watched then. None while the Mac has no
  network, and "Not running" is never one. On by default
- **Daily summary**, at the hour you pick: "Yesterday: $4.20 across 23 turns"
- **Agent banners**: "needs you" (ignores quiet hours by default, opt-out; a
  turn that stopped on an error sends one too, until its session goes on) and
  "finished a turn" (opt-in; three seconds after a Claude Code turn, unless it
  goes on), each naming its source ("Claude Code" or
  "Codex")
- **When macOS blocks them**, delivers them without a banner or was never
  asked, Settings → Notifications says so and has the button for it. A limit
  alert macOS would not show is sent once they are allowed, if it still applies

Next: [Widgets and floating window](#widgets-and-floating-window).

## Widgets and floating window

- **Desktop widgets**: per-provider Small / Medium / Large (right-click →
  Edit Widget to pick the provider) and an "All providers" overview widget.
  A closed or signed-out provider's rows end with "Last known 14:05 · Not
  running" instead of a reset (a window Claude Code's status line fed within
  the hour keeps its countdown), and a window that has reset since its number
  was read says "reset 13:00". When Brioche has written nothing for an hour
  (it quit, the Mac slept or its screen stayed locked), every number is
  dimmed and the widget is dated
- **Floating mini window**: always on top, shows the leading window as a ring
  plus how many agent sessions are running. Drag it anywhere: it opens there
  again, and by itself after a relaunch if it was open. Right-click picks the
  provider, for it and the Dashboard

Next: [Keep awake with the lid closed](#keep-awake-with-the-lid-closed).

## Keep awake with the lid closed

Keeps a MacBook working with its lid closed for a set time, so agents carry on
in a bag or under a cat. Set it from the block above the island's footer; a ☾
in the menu bar says it is on. While the icon is hidden it moves to the notch's
right ear, unless the ears are off or that ear is showing a limit; the
island's block always says. The block and its switches in Settings show on a Mac
with a built-in display or a battery, and on any Mac while a mode is on or a
failure is showing.

- **Timed only**: days, hours and minutes (the fields stop at 7, 24 and 60), 1 minute to 7d 23h 59m, then **Apply**;
  more than that is brought down to it on Apply, and the block says so.
  The block shows "Awake until 18:40 · 4h 52m left" and **Cancel**; Apply
  again replaces the deadline. The menu bar tooltip's first line says until when
- **Ends by itself**: at the deadline, even when Brioche is not running; on
  battery below 25% (Settings → General → Keep awake → **End below 25% on
  battery**, on by default); when the Mac overheats with the lid closed,
  within a minute of the lid closing when macOS rates its thermal state
  critical and within two at serious (**End when the Mac overheats with the
  lid closed**, off until you turn it on; macOS gives a level, not degrees);
  and at a restart, after which nothing resumes. The block says when and why
  it ended until you dismiss it or apply again, and "The Mac is running hot"
  under the countdown while it is that hot
- **Sleep at the end**: when the mode ends at the deadline, at the battery
  floor, for heat, on Cancel or Reset, or through a helper restart while it
  was on, and
  the lid is closed with no external display keeping the Mac awake, the Mac
  goes to sleep. A helper switched off in Login Items only clears the flag
- **One-time approval**: the first Apply installs a helper,
  `omelette-keepawake`, that runs as root under launchd and sets macOS's sleep
  flag (`pmset disablesleep`). macOS announces it as **Background Items
  Added**; switch Brioche on (Omelette, if your copy updated from before 4.0)
  in System Settings → General → Login Items & Extensions, then press Apply again. macOS may ask for your password there
- **Reset**: Settings → Advanced → **Reset keep awake** asks first, then ends
  the mode, clears the flag, removes the helper from Login Items and puts the
  battery and heat switches and the last duration back. It asks for an administrator
  password only when the helper cannot clear the flag; the line under it shows
  what `pmset -g` reports
- **Before deleting Brioche, press Reset keep awake.** An app deleted while
  keep awake is on leaves the flag set, and the Mac never sleeps, lid open or
  closed, until you run `sudo pmset -a disablesleep 0` in Terminal

Next: [Settings](#settings).

## Settings

A sidebar window with seven tabs.

- **General**: launch at login (and whether macOS still wants your approval),
  Island on displays without a notch, the key that opens the island, a "Count
  down remaining instead of used" switch that turns every ring, bar and percent
  around, refresh interval, the
  keep-awake battery and heat switches, the names you gave your projects with
  Add… and a Remove for each, automatic updates and Check now, the
  version, **What's new** and the GitHub link
- **Menu bar**: Show in menu bar, then what the icon shows: the percentage
  mode, which providers, agents
- **Pet**: the pet on or off, the ears, the animal and its colourway
- **Providers**: one row per provider with its source, status and switch
  (Claude's too: off means not polled at all), and Forget last known
  inline. With every provider off, the menu bar, island and widgets say so.
  A signed-out Claude's row offers the way out that fits: **Sign in** when
  Claude Code is installed, the install link when it is not, and **Grant
  keychain access** when macOS keeps the sign-in from Brioche
- **Notifications**: whether macOS lets them through, the two limit warnings,
  timing alerts, provider problems, agent alerts, quiet hours and the daily
  summary with its hour
- **Integrations**: Claude Code (hooks, status line, MCP server), Codex
  (hooks, `notify`, MCP server, the trust line), the Allow/Deny switch and the
  one for its keys, Command line (PATH)
- **Advanced**: keychain access, optional Admin API key, pay-as-you-go
  weekly budget, the `anthropic-beta` flag, agent diagnostics (socket, last
  event, the pending/answered/expired counts), replay the welcome tour,
  Reset keep awake, reset all settings (Launch at login, the Admin API key and
  the integrations stay)

A row with more to say has an ⓘ; an integration's shows what Enable will write.

Old deep links still open the right tab (Agents → Integrations, Account →
Providers).

Next: [How it works](#how-it-works).

## How it works

Reads the OAuth token that **Claude Code** stores in your macOS Keychain
(item name `Claude Code-credentials`) and calls
`https://api.anthropic.com/api/oauth/usage`, the same undocumented endpoint
Claude Code itself uses for its `/usage` command and status line. Brioche
never refreshes that token itself and keeps it in memory only: when it has
expired (it lives 8 hours), Brioche starts Claude Code for a few seconds so
Claude Code renews it. With no Claude Code sign-in on the Mac (the Claude app
alone), **Sign in** in the island opens Terminal on Claude Code's own
`claude auth login`. Brioche writes that command to
`~/Library/Application Support/UsageTracker/claude-sign-in.command` for
Terminal to run and leaves it there; it holds no secret. The plan's name
comes from Claude Code's `~/.claude.json`: Brioche reads only
`oauthAccount.planDisplayName` and `organizationRateLimitTier` from it, keeps
nothing else, and uses the name only when that tier is the signed-in
credential's. When `brioche statusline` is Claude Code's status line
(Settings → Integrations → Claude Code), Claude Code hands it the same
5-hour and weekly numbers with each answer; Brioche shows those two a
second later whenever they are newer than the endpoint's, and the
island's Claude page says "from Claude Code" and how old they are. The
model-scoped windows, credit pools and extra usage still come from the
endpoint alone.
Other providers are read the same reuse-what's-already-there way: the local
Codex CLI's RPC server, a running Antigravity's local language server (while
the app is closed or not answering, or is version 2.34 or later, Antigravity's
own `agy` CLI), the local
Grok CLI (with a grok.com fallback), or Mistral's billing API with the API key
the `vibe` CLI keeps in your keychain or `~/.vibe/.env`.

Cost and the History calendar are read from the CLIs' own logs, so they reach back as far
as those logs do — up to a year. Claude Code deletes its local transcripts
after 30 days by default; raise `cleanupPeriodDays` in `~/.claude/settings.json`
to keep a year of them:

```json
{
  "cleanupPeriodDays": 365
}
```

vibe drops the early steps of a long session from its log. Brioche keeps what it
has already counted from `~/.vibe/logs`, with each session's title and folder,
in `vibe-usage-ledger-v1.json` in its Application Support folder, so those days
keep their tokens.

- Uses only your own credentials, obtained by the tools themselves. Sign in
  runs Claude Code's own sign-in in Terminal; Brioche never sees a password
  and never asks for a token
- Talks only to: `api.anthropic.com` (usage endpoint, plus Enterprise cost
  reports if you add an Admin API key), `models.dev` (public pricing data),
  `cloudcode-pa.googleapis.com` and `oauth2.googleapis.com` (Antigravity's quota
  while neither the app nor agy gives a reading, with the sign-in CodexBar saved
  in `~/.codexbar/antigravity/oauth_creds.json` or handed to Brioche in the
  `ANTIGRAVITY_OAUTH_CREDENTIALS_JSON` variable, whenever the Antigravity
  provider is on and one of the two is there), `grok.com` and
  `cli-chat-proxy.grok.com` (Grok's plan tier on each poll and its billing when
  the CLI can't answer, with the sign-in the Grok CLI saved, whenever the Grok
  provider is on), `api.mistral.ai` (Mistral's plan and allowances, with the
  API key the vibe CLI saved, whenever the Mistral provider is on), `github.com` and
  `adxd-og.github.io` (Sparkle update feed and DMG download), and local RPC
  to the Codex CLI, to Antigravity's language server and, when you click a
  session running in cmux, to cmux's local socket (the one its shell named,
  else cmux's usual places; only a listener running as you is told
  anything). The `agy` CLI, when
  Brioche runs it, talks to Google itself under its own sign-in
- While Antigravity is closed or not answering, or is version 2.34 or later,
  runs its CLI as
  `agy -p /usage` in the background about every five minutes and stops it
  after 45 s or on a normal quit. agy gets none of Brioche's environment
  beyond HOME, USER, LOGNAME, TMPDIR, LANG and a system PATH, and logs the run
  to one file, `agy-usage.log` in Brioche's Application Support folder;
  Brioche reads only the quota it prints, and skips the run unless the login
  keychain is unlocked
- When Claude Code's sign-in has expired, starts `claude` (the one on your
  PATH, else the Claude app's own copy) on a terminal of its own in
  `~/Library/Application Support/UsageTracker/ClaudeRenewal` for 8 s, at most
  every 5 minutes, and only while the login keychain is unlocked and Claude
  Code's item reads without a prompt; quitting Brioche stops it. Nothing is
  typed into it (it only gets a terminal's answer when it asks where the
  cursor is) and no message is sent; it runs without `CLAUDE_CONFIG_DIR`,
  `CLAUDE_CODE_OAUTH_TOKEN`,
  `CLAUDECODE` or `ANTHROPIC_*`, with updates, telemetry and non-essential
  traffic switched off (on a fresh configuration Claude Code still fetches
  its plugin list), and talks to Anthropic as Claude Code always does. The
  transcripts in its own project folder under `~/.claude/projects` are
  removed; Claude Code's own bookkeeping (`history.jsonl`, `sessions/`, a
  `.claude.json` backup) stays
- Reads which version of Claude Code is installed, at launch and each time
  Settings opens, to know which hooks it may be given: from the path of the
  command in its usual folders and of the Claude app's own copy, or by running
  `claude --version` when the path doesn't say. When none of those folders has
  the command, it starts your login shell, once per launch, to ask for its
  `PATH`, unless the Claude app's own copy may be given only the eight events
  every version knows: no other copy changes that
- Agent status comes from a tiny `omelette-hook` helper inside the app that
  Claude Code and Codex run on their hook events. It hands each event to
  Brioche, prompts and tool input included, over a local Unix socket that only
  your account can open (0600, 64 KB cap: a larger event goes shortened,
  without its prompt and with its tool input cut). Brioche itself sends none of it off
  your Mac. In memory it keeps what its rows and banners show, which
  terminal to jump to, the folder the chat started in and the one its log is in.
  In `~/Library/Application Support/UsageTracker/` it
  writes:
  - `status.json` (below), for the sessions listed there: the session's id, the
    project's name, the chat's own name when it has one, the state and one
    activity line about the latest tool call, at most 80 characters (a command,
    a file's name, a search pattern, a question or a plan's title, for example),
    and what ended the last turn or what the session still waits for (`limit`,
    `limitBack`, `interrupted`, `background`, or `error` with its kind)
  - `worktrees.json`: the full path of a git worktree a session ran in, with
    the same folder in its repository, kept 366 days after its last use
  - `project-aliases.json`: the full path of each folder you gave a name, and
    the name: at most 200 names, 1,024 bytes a path and 2 MiB the file (a
    longer list is cut, a longer path is left out, a larger file is not read).
    Edit it by hand while Brioche is closed: it is read at launch. A damaged
    file is kept once, as
    `project-aliases.damaged.json`, when a name next changes. A link or a folder
    in its place is left alone, and no name is saved then
  - `agent-sessions.jsonl`: of a finished session, the agent, its id, the name
    of the project's folder (not yours for it), start and end, turns and how
    often it waited for you; each
    start of Brioche drops what is older than 90 days

  A banner, filed with macOS under the session's or the request's id, shows the
  project's name and the activity line, never the chat's own name. One that
  asks for permission also names
  the tool and adds what is behind it: a command's lines, or the first of them
  under the agent's description, a file's full path, an MCP call's arguments.
  One about a question or a plan adds the options or the opening lines. That
  text is cut at about 200 characters, and macOS
  keeps it as it keeps any delivered notification. When a permission request is
  held, the system log gets the first eight characters of the session's id.
  From a hook event Brioche never writes the prompt itself or the contents a
  Write or an Edit carries. Every hook exits within 0.8 s except a permission
  request, which the helper holds open for up to 140 s so Brioche can answer
  Allow/Deny; a helper that gets no reply always fails safe
- While a session runs in a terminal, reads the Mac's process table (every
  process's id, parent, terminal and start time) and the CPU time and memory of
  your own processes, to add up what that terminal's processes cost: every
  30 s, every 5 s while the island or the Agents tab is open, never while no
  session has a terminal. Two totals per session come out of it; no process
  names or command lines are read for it
- On each poll, for Claude Code sessions active in the last 30 minutes, reads
  Claude Code's own list of its running processes in `~/.claude/sessions`: from
  each `<process id>.json` it takes only the session id, the process id and
  when the process started, to find the terminal of a session Brioche has had
  no hook event from yet, as after a restart. The key files in the same folder
  are never opened
- Keep awake's helper, `omelette-keepawake`, runs as root under launchd once
  you approve it in Login Items. It answers only Brioche signed by the same
  developer team, runs nothing but `/usr/bin/pmset`, reads the lid, the power
  source and macOS's thermal level, clears its own sleep flag
  every time it starts (a flag set by another tool or by hand is left alone,
  until an Apply takes it over: the end of that mode clears it),
  and exits a minute after it has nothing to do
- The `brioche` command-line tool and MCP server read
  `~/Library/Application Support/UsageTracker/status.json`, written after
  every poll and when a session's CPU or memory figures change (every 30 s
  at most while they only change, at once when a session gains or loses
  them). The chat titles in it come from each CLI's own logs: in Claude Code the
  name you gave the chat, else the title the CLI gave it or, in Claude Code and
  Codex when there is none, at most the first 80 characters of the first prompt.
  The name of a running agent's chat is the one you gave it, else the one Claude
  Code's hook sends, else the title the CLI gave it, and never the prompt: a
  Codex title is left out until Brioche has read the chat's first prompt and
  seen that the title is not its opening. An
  agent you connect to the MCP
  server receives what the file holds, activity lines and chat titles included,
  and passes it on to its own model. The tool and the server print no string
  from the file before dropping control, bidi and other invisible characters.
  They never start the app, open a socket, or touch the network,
  and write one thing only: when Claude Code hands `brioche statusline` its
  5-hour and weekly limits, the tool leaves them, with the session's id and
  the time, in `~/Library/Application Support/UsageTracker/statusline/`, a
  folder only you can open, one small file per session, for Brioche to read
- Polls at human-paced intervals (default 60s), honours server `Retry-After`.
  While Claude Code's status line has fed Claude's numbers in the last 5
  minutes and Claude's last answer was good, Claude's usage endpoint is asked
  at most every 5 minutes (or at your interval, if that is slower); after a
  failed answer it is asked again at the next poll, and opening the island
  still asks at once
- **No telemetry, no analytics.** Usage history and cost accounting stay
  on your Mac
- Open source end to end. Audit anything above

Next: [Requirements](#requirements).

## Requirements

- macOS 26 (Tahoe) or newer from version 3.0 on
- On macOS 14 or 15, [Omelette 2.7.1](../../releases/tag/v2.7.1) is the last version
  that runs; an installed copy stays on it and is not offered 3.0
- [Claude Code](https://docs.anthropic.com/claude-code) or the Claude app.
  Without a Claude Code sign-in, **Sign in** in the island runs Claude
  Code's own sign-in in Terminal
- Works with Pro / Max / Team / Enterprise subscriptions **and**
  pay-as-you-go Enterprise accounts
- Optional: Codex CLI (ChatGPT sign-in), Antigravity (Google sign-in; version
  2.34 and later also need its
  [`agy` CLI](https://antigravity.google/product/antigravity-cli):
  `brew install --cask antigravity-cli`, then run `agy` and sign in once), Grok
  CLI (xAI sign-in) and/or Mistral's vibe CLI (signed in with an API key) for
  their providers
- No extra setup for the terminal: Terminal, iTerm2, tmux and every other
  supported host but cmux work out of the box
- cmux needs one setting for the jump to land on the exact tab: in cmux,
  Settings → Automation → **Socket Control Mode** → **Automation mode**. Its
  default, **cmux processes only**, turns Brioche away, and a click then only
  brings cmux forward. Automation mode lets every app running as you control
  cmux, not Brioche alone

Next: [Install](#install).

## Install

1. Download the latest `Brioche.dmg` from [Releases](../../releases)
2. Open the DMG and drag `Brioche.app` to `~/Applications/` (or `/Applications/`).
   Upgrading from Usage Checker ≤ 1.5? Delete the old `UsageChecker.app` first.
   Settings, history and widgets carry over automatically.

   Upgrading from Omelette? You don't need the DMG: it updates itself, stays
   `Omelette.app` on disk and keeps everything. If you install the DMG anyway,
   delete `Omelette.app` first (press **Reset keep awake** in Settings → Advanced
   before that, if you use keep awake), so one copy runs.
3. Launch it. In the welcome tour, press **Grant access**: macOS asks to read the
   `Claude Code-credentials` Keychain item. Click **Always Allow**. From then on Brioche reads it
   without that dialog and keeps what it read in memory only. It can
   reappear after something resets the item's access list (a reinstall, or a
   differently signed build); Settings → Advanced → **Request keychain access
   now** brings it back on demand
4. Click the notch, or the black pill at the top of a display without one, to
   open Brioche. A display narrower than 1280 pt has no pill: use the notch or
   pill on another display, or turn on Settings → Menu bar → **Show in menu
   bar** and click the icon. With no display showing the island the icon is
   always there
5. That's the last manual install. Updates arrive automatically via Sparkle
   (signed & notarized), or on demand via Settings → General → **Check now**.
   The first launch after an update opens **What's new** once: what the releases
   you missed brought, five cards at most, with the switches that go with them

Next: [Build from source](#build-from-source).

## Build from source

See [CONTRIBUTING.md](CONTRIBUTING.md).

TL;DR:
```bash
brew install xcodegen
./scripts/setup.sh      # creates signing.xcconfig from the example
./scripts/build_dmg.sh
```

Next: [Disclaimer](#disclaimer).

## Disclaimer

`/api/oauth/usage` is an **undocumented** endpoint that the official Claude Code CLI uses internally. Anthropic may change or remove it at any time. If that happens, Brioche keeps showing Claude's last known numbers, dimmed, and says Error until it's updated.

Brioche is **not** affiliated with or endorsed by Anthropic.

Next: [License](#license).

## License

[MIT](LICENSE). Do what you like, no warranty.
