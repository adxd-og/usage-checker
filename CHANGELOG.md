# Changelog

All notable changes to Brioche (formerly Omelette, before that Usage Checker) will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [4.5.0] — 2026-12-24

### Agents
- A row that waits for Allow or Deny shows the first three lines of the command,
  with the agent's own description in quotes, and the time left to answer.
- A request to run a command outside Claude Code's sandbox, or in the
  background, says so beside Allow and in the banner.
- Names and commands an agent sends are written legibly beside Allow and in the
  banner: control and direction characters are written out, and " ⏎ " marks a
  line break in the banner. The chevron opens the full text.
- The banner for a command nobody described shows all its lines, and "…" when it
  is cut.
- Allow and Deny wait half a second after a request appears or the list moves,
  so a click can't land on a request you haven't read.
- Allow and Deny leave "Allowed" or "Denied" on the row for two seconds; a
  request that goes back says "Back in the terminal".
- After Allow or Deny the agent stops counting as waiting at once: in the menu
  bar, on the pet and the ears, and in `brioche status`.
- The agents list puts the longest wait on top, and rows keep their order and
  height while the pointer is over it.
- The waiting state is called "Needs you" everywhere: rows, banner, pet and
  ears.
- The state dot has a shape as well as a colour: filled while working, a check
  when done, a ring when idle.
- "Install hooks" is the name of the button that installs them.
- A click on an agent whose terminal is gone, or isn't known, opens the project
  folder and says so on the row; the island stays open.
- cmux: a click on an agent selects its exact tab; only the app came forward.
  cmux has to let other apps use its socket first (README, Requirements). Fixed
  from cmux's source; not yet tried on a running cmux.
- A jump that brings cmux forward without its tab says so: the first time on the
  row, then in the row's tooltip.
- A live row says the chat's own name after the project ("Usage tracker · auth
  refactor"): the one you gave it, or the one Claude Code or Codex did. Banners
  keep the project alone.
- When two running agents share a project, a narrow row shortens the project so
  that the names show; a row's tooltip says both.
- History and Limits: a chat you renamed in Claude Code goes by that name.
- Chat names from Claude Code, Codex and Mistral's vibe lose control, direction
  and other invisible characters, and are cut at 80 characters.
- A Claude Code turn that stops on a usage limit says when the limit is back,
  since when once that hour has passed, or "Rate limited", instead of staying
  "Working".
- A turn that stops on another error says which ("Stopped: server error"), stays
  at full strength and sends one banner under the needs-you switch, which goes
  when the agent goes on.
- A limit that reset while the Mac slept needs you: "Limit is back · press
  Enter".
- A turn you interrupted says "Interrupted", and its open question is gone.
- A turn that left agents running in the background says "Waiting for 2
  background agents", and "finished" waits for them.
- "Finished" comes three seconds after the turn, and not at all when Claude Code
  goes on by itself.
- An event that arrives late changes nothing: a tool call after its turn has
  ended does not put the row back to "Working", and the end of a turn after the
  next prompt does not finish the new one.
- The "finished" banner counts turns only for an agent Brioche saw begin; after
  a restart it said "1 turn" about a long chat.
- A working agent stays working when its start event comes late or its context
  is compacted in the middle of a turn.
- After Brioche restarts, a Claude Code agent in a terminal shows its memory and
  CPU again and a click brings its terminal forward (the exact tab in Terminal
  and iTerm2) without waiting for the agent's next hook event. Under tmux a
  click still opens the folder until then.
- Agents that share a terminal: its CPU and memory go to the one heard from
  last.
- A project's name is written the same way on every notification, the agent's
  row, its tooltip, the rename field, the pet's line, the ear's tooltip and the
  VoiceOver announcement: a character that shows nothing or turns the text round
  is written out.
- An agent's question or plan in a notification without buttons is written as
  beside Allow: each line legible, no control character drawn raw.
- A request too long to send whole says so beside Allow, also when the part that
  arrived shows nothing, and on the banner and the row when nothing of it
  arrived.
- A tool Brioche does not know shows its command beside Allow, with the marks a
  shell command gets.
- A command with runs of blanks reads the same on the notification, the buttons
  and the row.
- macOS's automation prompt says the click is on the agent's row.

### Project names
- A project can have a name of your own, up to 40 characters: **Rename
  project…** in a live row's context menu, or **Add…** in Settings › General for
  any folder. Brioche, its notifications, `brioche status --json` and the MCP
  server use it for every chat started in that folder; the folder is not touched
  and stays in the tooltip.
- Settings › General lists the project names you gave, with a Remove for each.

### Limits
- A used-up limit says "Limit reached · back at 14:05" on the provider's page
  and in the Overview, and its tile says when it is back.
- With two windows at their limit, "back at" is the later reset everywhere: the
  tile, the page, the Overview, the ear and the chat rows.
- "Almost at the limit", the ears, the pet, the menu bar's pulse and the final
  warning all start at the one percent you set (95% unless you change it). The
  ears and the pet started at 90%.
- A window is last known by its own reading: one that Claude Code's status line
  keeps current stays live while Claude itself cannot be read.
- A provider whose limits are last known makes no claim about now: its page
  keeps the numbers and their date, with a grey ring and without a status, a
  pace or "resets now".
- A provider's page and the menu bar's tooltip show the current "Last 7 days"
  while its limits are last known, and for Claude on a subscription.
- "Can't refresh" says which provider failed and why, names the day when the
  data is not today's, and has a Retry under it.

### Notifications
- A limit you ran out of says once when it is back, also after a relaunch, and
  names what is still at its limit; a week for one model alone is named there
  and has no banner of its own. It waits for quiet hours to end, and is dropped
  if the limit has been used since. Same switch as "about to reset".
- A weekly limit warns once when, at its average pace, it would run out more
  than 12 hours before it resets, and says when. Same switch as "burning fast".
- New, off by default: a weekly limit that resets within a day with more than
  half of it unused says so.
- A session window that ran out says that it is back; it said that it resets in
  15 minutes.
- A limit that Claude Code's status line keeps current sends its alerts while
  Claude's own answer fails.
- New: one notification when a provider is still signed out or can't be read
  after six minutes, because its limits are not being watched then. It is taken
  back when the provider answers again, and none comes while the Mac has no
  network. Settings › Notifications › Provider problems, on by default.
- Limit notifications count the way you do: "82% used", or "18% left" with Count
  down remaining on.
- A limit alert or a daily summary that macOS would not have shown is not
  counted as sent: it comes once notifications are allowed, if it still applies.
- The daily summary's hour can be chosen, and its row says when quiet hours hold
  it. It says "1 turn" for one turn and groups thousands ("1,200 turns").
- The first warning can't be set at or above the final one, and both say "used".
- Settings › Notifications: "Session timing" is "Timing", its switches name what
  they cover, and it is shown while limit alerts are on.
- The help on quiet hours says which alerts wait for their end and which are
  dropped.
- The pace alert's lead is bounded, five minutes to a day: a number written from
  outside does not stop the app.
- The denied-notifications caption reads "Nothing on this page is shown until
  macOS lets Brioche show it."

### Keyboard
- Allow or Deny the one waiting request from any app with ⌃⌥⌘↩ and ⌃⌥⌘⌫; a line
  under the notch says what was answered, or that nothing was, and with several
  waiting the island opens instead (Settings › Integrations, off by default).
  The island also opens, and nothing is answered, while another agent needs you
  for something else.
- ⌃⌥⌘Space opens and closes the island from any app (Settings › General, off by
  default).
- While you type in the island, ⌘0–⌘9 and the two-finger swipe do not leave the
  page.
- The answer keys' help says they answer from any app but the agent's own
  terminal, and: "In the half second after an agent begins to wait, or one of
  several stops, nothing is answered and Brioche says so."

### Island
- On a display without a notch, the pill's switch says that menu bar icons can
  end up under it.

### Menu bar and floating window
- Dollars worked out from local logs say they are API-equivalent in the tooltip
  and the floating window, and carry "≈" in the menu bar, wherever the
  provider's page says so.
- The tooltip and the floating window name the provider, with its plan after it.
- The tooltip's "Updated …" is right when you point at it.
- The floating window opens where it was left, comes back after a relaunch, and
  picks its provider on right-click.
- The floating window says "Last known" and its time under a ring that is last
  known; it read "resets now".

### Dashboard
- Overview's cost card shows the month so far ("December so far"), the same days
  of last month and the last three months, in API-list-price equivalents. The
  change beside the month compares whole days, through yesterday, and is left
  out where the log holds too few of last month's days. A month the log begins
  in says from which day ("from 12 Aug"); a month from before Brioche kept its
  own record may read low. The month replaces "Last 30 days", which the bars
  still draw. Claude, Codex, Grok and Mistral.
- Insights has a new card, "Where the tokens went", for Claude and Codex: the
  share of the last 30 days' API-list-price cost that went to sub-agents, to
  rebuilding the cache after a break, and to re-reading context above 200k
  tokens. Codex's logs carry no cache writes so far, so it has no line for
  rebuilds.
- Limits: a "cold start" is a turn that writes a chat's context to the cache
  again after a break longer than the cache lasts. Many breaks were missed
  before, so expect more of them. The first turn after a compaction does not
  count as one. Codex chats show none.
- "Dashboard" on a provider's page opens the Dashboard on that provider.
- ⌘1 to ⌘5 switch the Dashboard's tabs; the Agents tab's source filter has no
  number keys.
- Insights shows "Loading…" instead of zeros or the last provider's figures.
- Opening History keeps the Agents tab's 5h range.
- A double-click on the window's top strip zooms it, or minimizes it or does
  nothing, as the Mac's title-bar setting says.

### Welcome tour
- The first launch asks for notifications only after the tour has said what they
  are; if the tour ends without an answer, macOS asks then. The offer to turn on
  agent status waits until macOS will show it.
- Skip is on every page but the last, Return continues, Esc skips, and closing
  the window ends the tour.
- It says that the permission hook can hold a request for up to two minutes, and
  has the switch for it.
- Its last page offers Launch at login, the first time. From a disk image the
  switch is off, with the reason.
- The tour and Settings › Integrations say that the hooks hand Brioche each
  event, prompts included; that Brioche reads it on this Mac and sends it to no
  server; and that a short activity line and the chat's name go into its status
  file, which an agent that asks Brioche's MCP server receives. Both said that
  only three fields are sent.
- It opens at once, and granting keychain access does not freeze the app.

### What's new
- After an update, Brioche opens What's new once: a card per feature of every
  release you missed, newest first, five at most, with the switch or button it
  needs.
- Settings › General › What's new shows the newest five at any time.

### Settings
- Integrations offers "Update to show errors and interrupts" when your Claude
  Code knows the newer hooks. The hooks you have keep working, Allow / Deny
  included.
- Integrations says when the hooks are more than your Claude Code knows, and
  when an older second copy of it keeps some of them off.
- Brioche asks which version of Claude Code is installed, at launch and when
  Settings opens: from its folder's name, or else with `claude --version`. Your
  login shell is started for it only when no copy is in the usual places.
- Notifications says when macOS blocks them, delivers them without a banner or
  was never asked, with a button for each.
- Launch at login shows what macOS did: "Needs approval in Login Items" with a
  button, or the error.
- "Reset all settings" leaves Launch at login alone; its dialog names what it
  resets and what stays.
- "Show in menu bar" is at the top of the Menu bar tab, which dims while it is
  off; "Count down remaining" moved to General.
- The Admin API key: a save that failed keeps the key in the field and says why,
  and the stored key stays readable; Delete asks first, and says when it could
  not.
- A row with more to say has an info button; an integration's shows what Enable
  will write.
- Integrations opens at once with a large `~/.claude.json`, and a row reads
  "Checking…" until its state is known.
- The MCP server's help says that the agent that asks receives the answer; it
  said that nothing leaves your Mac.
- Hints that pointed at "Settings › Agents" name Integrations, and both the tour
  and Settings say that opening Brioche again opens the island.
- A settings file of Claude Code or Codex that is a symbolic link (a dotfiles
  folder) stays a link: Brioche writes the file it leads to. It replaced the
  link with a regular file.
- A setting you have changed in Brioche since it started also follows a change
  made outside it (`defaults write`, or a second copy of the app); until now
  that took a relaunch.
- A refresh interval set outside Brioche to a number too long to wait stops
  nothing: Brioche waits a day at the most.

### Providers
- Antigravity 2.34 and later, while open, says "Needs agy" and what to do,
  instead of "Not running" and a button to open the app: how to get
  Antigravity's `agy` CLI when there is none, or to run it and sign in when it
  gives no reading (#15).
- An `agy` installed with Homebrew is found when Brioche starts from Finder or
  at login, and one installed while Brioche runs is asked at the next poll. An
  `agy` that leads into an application is skipped, whatever the case of its
  path.
- "Grant keychain access" is in the island and on the Claude row of Settings ›
  Providers, with the answer under it, and does not freeze the app.
- A signed-out provider's state reads "Sign in needed"; "Sign in" is the button.
- Claude: an `anthropic-beta` header in Settings › Advanced that is not one line
  of plain ASCII, 256 characters at the most, is not sent; the default is.
- Settings › Providers: Antigravity's source reads "agy CLI; IDE, or app before
  2.34".

### Keep awake
- Keep awake ends when the chosen time has passed even if the Mac's clock is set
  back, and the helper keeps looking at the battery and the heat once a minute
  meanwhile. These three fixes take effect once a mode started before the update
  has ended.
- One failed reading of the lid does not pause the heat guard or the sleep at
  the end of the mode.
- A keep-awake state file with one damaged field does not leave the Mac unable
  to sleep after a restart.
- The block shows only on a Mac with a built-in display or a battery, or while a
  mode is on or a failure is showing.
- Return applies, Esc leaves the field before it closes the island, and the
  block says that the first Apply needs an approval in macOS.

### Widgets
- A closed or signed-out provider's rows say when its numbers were true and why
  they stopped: "Last known 14:05 · Not running", in place of the reset. The
  small widget says it under the ring.
- Windows Claude Code still reports while Claude itself cannot be read stay
  live, with their resets, and are dated by their own reading.
- A window that has reset since its number was read says "reset 13:00" instead
  of "now", and its old percent is dimmed. With five providers listed, the one
  row each has goes to a window that is still running.
- When Brioche has written nothing for an hour (it quit, or the Mac was asleep
  or locked), the widget's numbers are dimmed and it is dated ("Last known
  14:05", with the day once it is yesterday's).
- "Updated 5 min ago" and "in 2h" keep moving between refreshes, every five
  minutes.
- Only numbers, rings and bars are dimmed, never names or dates. No text is
  smaller than 10 pt (it was 8 and 9), and the small lines can be read in light
  mode too.

### Wording and figures
- A length of time is written one way: "2h 5m", "2h", "45m", "1d 2h", and an age
  "5m ago" or "3d ago"; the last minute is "1m", not "0m".
- Percents have no space before the sign: "25%", "≈ 4.2%".
- Dollars are written the US way whatever the Mac's region: "$1,234.50", whole
  from $10,000.
- A figure exactly on a half rounds up everywhere, so a percent can differ by
  one, and a dollar figure by one cent or one dollar, from 4.4.0.
- Token counts are written one way ("10.0k"), a count just under a million reads
  "1.0M" instead of "1000.0k", and Limits' estimates read "≈ 130M tokens".
- A conversation is a chat, the five-hour window a session, and what runs an
  agent: History's list is "Chats", the island counts "4 agents", the Agents
  tab's figure is "Finished agents".
- Quiet hours and the daily summary's hour follow the Mac's 12 or 24-hour clock.

### CLI and MCP
- `brioche status` prints "2 need you" where it printed "2 needs you".
- `brioche status`, `brioche statusline` and the MCP server's sentences write
  figures as the app does: "resets in 1h", "resets in 3d", "resets in 1m",
  "cache 1h", "$1,234.50", "$12,885", "1.0M tokens". `status.json`, `--json` and
  the tools' schemas keep their figures as they are.
- `status.json` and `get_agents`: a live session has an optional `title`, and
  the agents' sentence says it after the project.
- `status.json` and `get_agents` carry an optional `reason` and `error` for a
  live session, and `get_agents` says them in words.
- `get_usage`'s advice counts a window Claude Code's status line feeds as
  current while the provider cannot be read, and `brioche status` and
  `brioche statusline` date each window by its own reading.
- `brioche status` prints "Needs agy" for an Antigravity with no numbers to
  show, and `status.json` can say `"state": "unavailable"`. A `brioche` from
  4.4.0 or earlier prints "No data" for that state.

### Accessibility
- VoiceOver hears the command and the project on Allow and Deny, and the agent's
  description after them as its own words; "Allowed", "Denied" and "Back in the
  terminal" are announced.
- A provider's page reads the reset and the pace; an ear at a used-up limit says
  when it is back.
- VoiceOver calls the Providers switches "Track Claude" and so on, and a
  provider's state says that it shows how to fix it.
- VoiceOver reads the pet's mood, and what it does as a separate hint without
  naming a gesture.
- Warnings and errors in words are darker in light mode: "Almost at the limit",
  "Sign in expired" and a failed action can be read on a white card.
- A last-known provider's rings, bars and figures are dimmed once, by one
  strength; its name, state and dates keep their colour, and a figure set in
  grey keeps its ink.
- The widget's dollars for an account without limits stay readable when they are
  old.
- One set of greens, oranges and reds: the menu bar, the widget, the floating
  window and History's calendar use the island's. An agent that needs you is
  yolk everywhere.
- The dot beside the notch says why it is there: yolk for an agent, orange for a
  limit, red for a sign-in. Resting the pointer on an ear says it in words.
- With Differentiate Without Colour on, the lines of History's quota chart have
  patterns and the calendar marks the days near a limit.
- The focus ring can be seen, in light and in dark, and provider tiles and agent
  rows have one.
- Links answer wherever they light up; an agent's chevron, "unused windows", the
  "i" beside a setting and the floating window's close mark are easier to hit.
- A chat's whole name is its row's tooltip and the first line of the open chat;
  model and sub-agent names that are cut have a tooltip too.
- Every card and page title is a heading.
- History's charts, the Limits timeline, the Overview's 30 days and the calendar
  can be read, day by day.
- A chat's row is one sentence; a provider's tile says the line beside its ring
  (when its window resets, how long credits last, a spend limit's dollars, when
  a last-known number was true), or what was spent where there is no window; the
  cost tile says its week; a range says "Last 7 days" and not "7d tab".
- Opening a provider's page and going back takes VoiceOver with you.
- An agent that begins to wait while the island is open is said aloud; several
  at once as the count of all who wait.
- With Reduce Motion on, rings, bars, segments, the menu bar and the welcome
  tour change at once.

### Fixes
- A broken number or label from a provider does not crash Brioche or its
  command-line tool, the Limits tab included: a percent past 9999 reads
  "9999%+", and one that is no number "–".
- Names and error messages from a provider are shown without hidden characters.
  A name longer than 64 characters and a message longer than 200 end in "…".
- A Grok turn with a damaged date is not counted as today's.
- A token count or a date in a local log that no real turn has stays out of the
  totals: Brioche does not crash on it. Figures already saved are not rewritten.
- A growing vibe journal is read from where the last read stopped, not whole at
  every poll.
- A models.dev answer longer than 32 MiB counts as a failed fetch, and the
  prices in use stay.
- A turn priced before models.dev answered is priced again once its prices
  arrive.

## [4.4.0] — 2026-11-23

### Providers
- Mistral: a model models.dev lists is named as it names it ("Mistral Large 4",
  "GLM-5.3") in the Overview and History; it was spelled from the id ("Mistral
  Large 4 0 3"). A model it does not list keeps the id's spelling.
- A price models.dev lists that nobody would charge (a rate that is negative,
  not a number or above $10,000 per million tokens) is ignored, when fetched
  and when read from the copy on disk: the model shows tokens without dollars,
  and a Claude model is priced from the built-in table.
- A rate-limit wait (`Retry-After`) counts as at most a day, and its date form
  is measured against the clock; an infinite or oversized one no longer crashes
  the app where a provider's 429 is put into words.

### Dashboard
- Limits: a provider without limit analytics says the tab is available for
  Claude and Codex only; it said analytics needs a chat-level cost log, which
  Mistral has.

### Widgets
- All providers with five listed: a provider's one row is its window nearest the
  limit; it was always the session window when there was one. A promotional
  pool takes that row only when the provider has nothing else.

### Agents
- What each live session in a terminal costs the Mac: CPU (100% is one core,
  as in Activity Monitor) and memory of its processes, its tools' builds and
  tests included. The island's row ends with "212% · 3.4 GB" from 50% of one
  core or 4 GB up, except on a row that needs you; the Agents tab shows both
  for every such session. A session in an IDE panel, or one read from its
  CLI's log, shows nothing; of two sessions in one tab, only the newer one
  does, and a closed tab's session shows nothing once a new tab reuses its
  terminal. A figure never reads above every core busy.
- The "finished" banner no longer says "0 turns" for a session that was
  already at work when the app started.

### Settings
- Settings → Menu bar → Agents: **CPU figures** per core or for the whole Mac
  (100% is every core busy). The island's 50% threshold stays half of one core
  on either scale.

### Command line and MCP
- `status.json`, `brioche status --json` and MCP `get_agents` give each live
  session's `cpuPercent` (per core, to one decimal) and `memoryBytes`, absent
  until measured.
- `brioche statusline`: the model name Claude Code sends loses every character
  a terminal would not show, besides control characters: bidi overrides,
  zero-width spaces, the byte-order mark, the soft hyphen, line and paragraph
  separators. The joiners that shape Persian, the Indic scripts and emoji
  stay. The name is cut to 64 characters, and one with nothing to show reads
  "Claude".
- `brioche status`, `brioche status --json` and the MCP tools drop the same
  characters from every string they read from the app before printing it, in
  text and in JSON: a project's name, what a session is doing, a chat's title,
  a plan, a window's label, an id. A line break or a tab between two words
  leaves a space, spaces at a string's ends go, and a string with nothing
  left to show reads "?". A hook's payload or a folder's name could put an
  escape sequence in a terminal through these before. A `status.json` that
  starts with a byte-order mark or is not UTF-8 now reads as "Brioche is not
  running"; Brioche writes neither.

### Keep awake
- A heat guard, off until you turn it on: Settings → General → Keep awake →
  **End when the Mac overheats with the lid closed**. With it on, the mode ends
  by itself within a minute of the lid closing when macOS rates its thermal
  state critical, within two at serious. The Mac then goes to sleep and the
  island's card says "Ended 14:02 · the Mac was overheating". With the lid
  open nothing ends. macOS gives a level, not degrees.
- While the mode is on and the Mac is that hot, the card says "The Mac is
  running hot" under the countdown, whichever way the switch is.
- Every Apply turns the helper's guard on and Brioche then sets it to the
  switch at once. Reset keep awake turns the switch back off. With the switch on, a mode already on when
  Brioche updates runs under the previous helper, without the guard, until it
  ends; the card says "The heat guard starts after this mode ends."

## [4.3.0] — 2026-11-11

### Providers
- Mistral: the plan's Vibe and API allowances from Mistral's billing API, as a
  percent, as dollars of the monthly allowance and with their reset date, read
  with the API key the `vibe` CLI keeps. On by default where `~/.vibe` exists:
  Brioche then reads vibe's key and asks `api.mistral.ai`, at most once a
  minute. Settings → Providers turns it off.
- Mistral: when rate limited, Brioche waits as long as Mistral asks, between
  one and five minutes, and the other providers keep refreshing. `~/.vibe/.env`
  is read only as a regular file of up to 64 KB; otherwise the key comes from
  the keychain.
- A provider's page heads windows longer than a week **Monthly limits**
  (Mistral's allowances, Codex's monthly window on the free plan); it said
  Weekly limits.
- Mistral: today's and the week's cost and tokens from the `vibe` CLI's session
  logs, at models.dev list prices: always an API equivalent, never added to
  Mistral's monthly allowance.
- Mistral: the daily history and the chats in History and Insights;
  `brioche status` and the status line carry its cost, `brioche status --json`
  its chats.
- MCP `get_sessions` takes `provider: "mistral"`.
- The All providers widget lists five providers. With five on, each shows one
  window instead of two; an Admin API organisation beside all five is left out.
- Brioche reads `~/.vibe/logs/session/unified` and keeps what it has counted,
  with each session's title and folder, in `vibe-usage-ledger-v1.json` in its
  Application Support folder.

### Settings
- Settings → Pet: the ears' caption follows **Island on displays without a
  notch** at once; it kept the old wording until the tab was reopened.

### Agents
- A click on a session in tmux runs the reported tmux only when it is an
  executable called `tmux` and the pane is a pane id; anything else falls back
  to the usual paths. The status line drops control characters from the model
  name Claude Code sends.

### Privacy
- Network answers are no longer cached on disk. macOS's URL cache could keep an
  answer together with its request's `Authorization` header (Claude's sign-in
  token, Grok's) in `~/Library/Caches/com.usagetracker.app/Cache.db`; the cache
  is switched off and the old file is removed at launch.

## [4.2.0] — 2026-11-05

### Island
- Settings → General → **Island on displays without a notch** turns the pill
  off: a display without a notch is back to the menu bar icon and the panel
  under it, as before 4.1. The icon is forced on only while no display has a
  notch; with a MacBook's notch on screen, Show in menu bar decides. On by
  default.
- A second click on the menu bar icon closes the island again; it reopened it.

## [4.1.0] — 2026-11-03

### Island
- Displays without a notch get the island: an external display, a MacBook with
  its lid closed or a Mac without a notch shows a black pill in the middle of
  its menu bar, with the ears and the hover hint, and a click opens the island
  there. Displays under 1280 pt keep the panel; a display in a full-screen
  space or with its menu bar set to hide has no pill. The menu bar icon follows
  Show in menu bar, off by default, while a display shows the island, and is
  forced on while none does (a full-screen app on the only notchless display
  included); the first launch after the update opens the island once.
- "Last 7 days" in the cost tile counts Claude. On a subscription it was left out
  of the week and its split, while "Today" included it. A Mac with only Claude now
  shows the tile at all.
- A session that needs you keeps its project name in the agents card: "Needs you"
  opens the second line instead of following the name, which cut it to "Us…ker".
  The Dashboard's Agents tab is unchanged.

### Agents
- A session whose last answer, tool output or pasted prompt was very long (over
  64 KB) no longer stays "working": the hook sends what the app reads instead of
  dropping the event. Codex turns with long histories arrive too.

### Claude
- Claude's 5-hour and weekly numbers also come from Claude Code itself: when
  `brioche statusline` is your status line, each answer leaves Claude's limits
  in `~/Library/Application Support/UsageTracker/statusline/` and the island
  shows them a second later, marked "from Claude Code" with their age, when
  they are newer than the usage endpoint's. While they keep coming, the
  endpoint is asked at most every 5 minutes; opening the island still asks.
  `status.json`, MCP `get_usage` and history say which source each window had.
- Plans carry Anthropic's new names: Max 20x is "Claude Ultra", Max 5x is
  "Claude Max".
- The plan line says what Claude Code calls the plan (`~/.claude.json`), so the
  next rename shows without a Brioche update; the mapping above is the fallback.

## [4.0.0] — 2026-11-01

### Island
- The popover is now an island that grows out of the notch. On a Mac or display
  without a notch it is a panel under the menu bar icon.
- Opening and closing are animated. Reduce Motion turns them into a short
  cross-fade.
- A click on the notch opens the island; a click on the notch strip of the open
  island, a click anywhere outside it, or Esc at All closes it.
- Hover over the notch and it nudges down a little. Hover never opens.
- The first launch after an update on a notched Mac opens the island once, since
  the menu bar icon is gone.
- Closing it returns the keyboard to the app behind.
- The Dashboard, Settings, the tour and an update window are in Cmd+Tab, with a Dock
  icon and the app's menu, while one of them is open. Quit there stops Brioche;
  closing the last window does not.
- With no window on screen, a click on a Brioche notification or a double click on
  the app in Finder opens the island, not the Dashboard.

### Menu bar icon
- New switch: Settings › General › Menu bar icon › **Show in menu bar**. On a
  Mac with a notched display it is **off by default**, so the menu bar icon
  is hidden after the update: click the notch to open Brioche, or turn the
  switch on.
- With no notched display attached (lid closed, an external display only) the
  icon is always shown and the switch is locked on.
- While the icon is hidden, keep awake's ☾ moves to the notch's right ear.

### Layout and navigation
- Providers sit in a two-column grid; the agents list, cost and keep awake
  below them.
- Click a provider's tile to open its page. **‹ All**, the provider logos,
  Esc, or a two-finger swipe right go back.
- **Shortcut change:** ⌘0 is All and ⌘1–⌘9 are the providers in display order
  (⌘1 was All). A digit with no provider behind it does nothing.
- With one provider on, its page is the home page: no ‹ All, no logos.
- Waiting agents stay reachable with every provider off, and from a sole
  provider's page.

### Pet
- A pixel pet lives beside your limits: cat, duck, dog or raccoon, each in
  three colourways.
- It shows what is going on: an agent waiting, Claude signed out, a limit at
  90 % or more, keep awake at night, agents working, all providers off.
- A click on the pet does what its line says: jump to the waiting agent, sign
  in, open the provider at 90 %, show keep awake, open Settings › Providers
  with all providers off. Otherwise it pats the pet.
- It idles, blinks, naps, plays hand-drawn events and looks up when a limit
  window resets. It animates only while the island is open and Reduce Motion
  is off.
- New tab Settings › Pet: show the pet, ears on or off, animal and colourway.
  The pet can be turned off. The tour gains a step to pick one.
- The pet's column is dropped on a display narrower than 1420 pt.
- A window for one model does not set it off, unless that is all a provider has.
  A provider switched off stops at once.

### Ears
- With the island closed, the notch grows an ear when something needs you: the
  pet's head (a neutral dot with the pet off) for a waiting agent, a signed-out
  Claude or a limit at 90 %, and the number on the right ear.
- A click on an ear does what it shows: one waiting agent is brought forward,
  otherwise the island opens on that provider, or on keep awake for ☾.
- Settings › Pet › **Ears beside the notch** turns them off. Only on a display
  with a notch.

### Name
- Omelette is now Brioche. Same app, same data: settings, history, the Claude
  sign-in, widgets and keep awake carry over.
- A new icon to match: a brioche with cat ears, drawn in the pets' pixels.
- An installed copy updates in place and stays `Omelette.app` on disk. A new
  download is `Brioche.app`; if you install it by hand, delete `Omelette.app`
  first.
- The command and the MCP server are `brioche` for new setups. `omelette` keeps
  working: hooks, status line and MCP entries already installed stay as they
  are, and Disable, then Enable in Settings › Integrations moves one to the new
  name.
- A file at `bin/brioche` that another tool put there is left alone, and new
  setups then use `omelette`.

## [3.3.0] — 2026-10-29

### Settings
- Claude has an on/off switch in Settings › Providers like Codex, Antigravity
  and Grok. It starts on wherever Claude is on this Mac (`~/.claude`, the
  Claude app, or a Claude reading Omelette kept). Off means off: Claude is not
  polled, its numbers, dollars and chats leave the menu bar, popover,
  dashboard, widgets, `omelette status`, the status line and the MCP tools,
  and the daily summary stops.

### Menu bar, popover and widgets
- With every provider switched off, the menu bar tooltip, the popover, the
  floating window and the widgets say "All providers are off" and point to
  Settings › Providers instead of "Loading…".
- Widgets: a provider widget pinned to a provider you switched off says so
  ("Claude is off") and points to Settings › Providers instead of "No data".

### Claude sign-in
- Sign in from the popover or Settings › Providers when Claude Code has no
  sign-in on this Mac, the Claude app alone included: Terminal opens on
  Claude Code's own `claude auth login`. Omelette never sees the password.
- An expired Claude Code sign-in (it lasts 8 hours) is renewed by starting
  Claude Code for a few seconds, at most every 5 minutes and only while the
  login keychain is unlocked and readable without a prompt. Nothing is typed
  into it and no message is sent; the transcripts in its own project folder
  are removed.
- A signed-out Claude says why (not signed in, expired, keychain permission,
  unreadable) and offers the way out that fits: Sign in, the install link,
  or Settings › Advanced.
- A Claude Code sign-out that keeps other keychain entries reads as signed
  out, with Sign in.
- Omelette keeps Claude Code's token in memory only. The keychain item where
  earlier versions kept a copy is removed once, silently.

## [3.2.0] — 2026-10-27

### Popover
- Keep awake with the lid closed: a block above the footer keeps the Mac
  awake with its lid closed for 1 minute to 7 d 23 h 59 min (days, hours and
  minutes typed by hand, each field stopping at 7, 24 or 60, then Apply; more
  than that is brought down to it on Apply). While on it shows "Awake until
  18:40 · 4 h 52 min left" and Cancel; Apply again replaces the deadline.
- When keep awake ends, the block says when and why (time is up, battery
  below 25 %, cancelled, a restart, the helper stopped) until you dismiss it
  or apply again.
- After the first Apply, the block says how to approve the helper and opens
  Login Items.
- The agents list gives way to the screen: on a small display such as a
  14-inch MacBook it shows two rows, on a large one five, and the rest
  scrolls inside the list, so the limits, keep awake and the footer stay on
  screen. The first open after this update sizes itself once.

### Menu bar
- A ☾ before the bars while keep awake is on; the tooltip's first line says
  until when.

### Settings
- General → Keep awake: "End below 25 % on battery", on by default; a change
  reaches a running mode at once.
- Advanced → Reset keep awake, after a confirmation, ends the mode, clears
  the sleep flag, removes the helper from Login Items and puts its two
  settings back. The line under it shows what `pmset -g` reports.

### Helper
- Keep awake runs a helper, `omelette-keepawake`, as root under launchd. The
  first Apply registers it; macOS announces it as "Background Items Added",
  and it works once Omelette is switched on in System Settings → General →
  Login Items & Extensions.
- The helper ends the mode on time and at the battery floor even when
  Omelette is not running, and clears its own sleep flag every time it starts,
  so nothing resumes after a restart; a flag set by another tool is left alone
  until an Apply takes it over, and the end of that mode clears it.
- When the mode ends at the deadline, at the battery floor, on Cancel or
  Reset, or through a helper restart while it was on, with the lid closed and
  no external display keeping the Mac awake, the Mac goes to sleep; a helper
  switched off in Login Items only clears the flag.
- Deleting Omelette while keep awake is on leaves the Mac unable to sleep
  until `sudo pmset -a disablesleep 0` is run in Terminal; press Reset keep
  awake before deleting it.

## [3.1.0] — 2026-10-17

### Antigravity
- Gemini 4 Argon's weekly limit on Pro plans has its own row instead of
  showing twice as "Gemini models" and "Gemini weekly". It no longer drives
  the Antigravity headline, the menu bar or alerts.
- While Antigravity is running, the "Gemini models" and "Claude & GPT models"
  rows are gone: each pool's 5-hour and weekly limits already have their own
  rows.
- `status.json` and MCP `get_usage` no longer publish `antigravity_gemini` /
  `antigravity_claude_gpt` while Antigravity is running; read the per-pool
  windows instead.
- With Antigravity closed, Argon's Low, Medium and High variants show as one
  row and no longer drive the headline.
- While Antigravity is closed or not answering and the `agy` CLI is
  installed, its limits stay current: Omelette asks `agy -p /usage` in the
  background about every five minutes, 5-hour and weekly limits apart, and
  stops it after 45 s or on a normal quit, instead of keeping the numbers
  from when the app was last open. A slow agy never holds the other
  providers' update. agy signs in by itself; Omelette never reads its
  credentials and skips the run unless the login keychain is unlocked.
  These runs log to one file, `agy-usage.log` in Omelette's Application
  Support folder, instead of adding a file to agy's own log folder each time.
- Argon's row takes the name Antigravity gives it, "Gemini 4 Argon", once
  agy has answered, and keeps it, the app open or not, after a relaunch too.
- Numbers kept from before this release come back in this release's shape
  while Antigravity is closed: Argon no longer shows twice or drives the
  headline, and the "Gemini models" and "Claude & GPT models" rows go where
  each pool has its own rows. After a relaunch, agy's readings keep the
  stored plan and account.

### Popover
- Weekly limits keep their row at 0 % (Antigravity's Gemini and Claude/GPT
  pools, Codex and Grok weeklies); only untouched per-model limits fold under
  "N unused windows".

### Dashboard
- New Limits tab for Claude and Codex: what filled the current session or
  weekly window, by chat or project, in percent points with API-list
  dollars. Use on claude.ai, the desktop app or another machine shows as
  Outside this Mac.
- The Limits tab's first card prices one percent of the window in dollars
  and tokens. A pay-as-you-go account sees its last 7 days (on Claude,
  against the weekly budget when one is set); an account with a monthly
  spend limit, its month against the limit.
- Grok and Antigravity say why the Limits tab is empty: they keep no
  chat-level cost log.
- The Limits tab's period picker reaches back through the past sessions
  and weeks of the last 31 days (pay as you go: the earlier 7-day blocks).
  Claude's windows (Codex's from this update on) are told apart by the
  reset time each reading reported, so a session that ended under 5 % is a
  window of its own and a limit restored mid-week no longer splits the
  week.
- A Limits timeline: one bar per half hour, stacked by the five largest
  projects, Other and Outside this Mac.
- A chat in the Limits list opens into its stretches, cut at compactions
  and cold starts, each with its first prompt, hours, share, dollars and
  what rebuilding the context cost.
- The price of a percent says when a percent buys clearly less than in
  the previous weeks, and when the costliest model changed.
- On the Limits tab, a chat run in a git worktree counts under the
  repository the worktree belongs to, also after the worktree is removed,
  once Omelette has seen a session run in that folder while the worktree
  existed.
- The first launch after this update reads the last 31 days of Claude
  transcripts once more in the background, to find their compactions and
  prompts.
- A limit restored mid-window keeps each chat's part of what still counts,
  on the Limits tab and in the shares `status.json` publishes, instead of
  landing in one half hour.

### Command line and MCP
- `status.json` and MCP `get_sessions` give each Claude and Codex chat its
  share of the current limits: `sessionShare` and `weekShare` in percentage
  points on a subscription, `budgetShare` of a set weekly budget or of the
  monthly spend limit. An estimate; a key is absent where the chat did not run
  in that window, 0 where it ran and moved nothing. `omelette status` prints
  what it printed before.

## [3.0.2] — 2026-10-04

### Claude
- Cloud session credits, claude.ai's prepaid pool for cloud sessions, show
  as dollars with their expiry: "$231 / $250" in the Claude tab and the
  menu-bar tooltip, "$231 used of $250" in `omelette status` and
  `get_usage`. They never trigger an alert and
  never appear as a percent in the widget, the dashboard's Overview or
  Settings. The menu bar, the popover, the floating window, the status line
  and the MCP advice lead with them only when they are all the account has.
- A funded credit pool Omelette does not know by name shows as "Included
  credits", never as an internal codename.

### Dashboard
- The Overview legend lists Extra usage credits and each credit pool as
  dollar rows after the usage windows, each with its own dot: "$0 / $10",
  "$231 / $250 · expires 5 Nov". No ring, and a spend limit that already
  has a ring is not listed twice.

## [3.0.1] — 2026-09-30

### Command line
- `omelette statusline` shows how long the session's prompt cache stays warm,
  `cache 47m`, right after the model and context bar: dim yellow in its last
  minute (last five on a 1-hour cache), `cache cold` in dim red once the next
  turn will write it again. Needs Claude Code 2.1.251 or later. If the timer
  does not appear in a running session, switch the status line off and on
  again in Settings → Integrations → Claude Code.

## [3.0.0] — 2026-09-26

### Requirements
- **Omelette 3.0 requires macOS 26.** The interface is native Liquid Glass with no
  fallback; 2.7.1 stays available to macOS 14–15 through the update feed.

### Popover
- **Redesigned on glass:** provider tiles, a cost tile for local spend, the agents
  group, and a footer with Dashboard, the floating window, Settings and Quit.
  The refresh button and the version link are gone (⌘R still refreshes;
  Settings → General has the version and the update check).
- An Antigravity that is not running reads "Last known HH:mm" instead of a reset
  countdown.
- Provider tabs cross-fade with a slight slide; off under Reduce Motion.
- The header's second line says "Just updated", as the dashboard does.

### Dashboard
- **A floating glass sidebar with four tabs:** Overview, Agents, History, Insights.
  The Activity tab is gone; its calendar lives in History → Calendar.
- The window's title bar is hidden and the traffic lights sit inside the sidebar.
- "Updated 7s ago" with a status dot replaces the sidebar footnote.
- Every control lights up under the pointer; focus rings show only while
  navigating with the keyboard.
- Tabs cross-fade; off under Reduce Motion.

### Overview
- Concentric rings per provider window; hovering or focusing a legend row
  magnifies its ring and shows its figure in the centre.
- The CLI card links to History and keeps today's spend by model (up to five rows);
  "Tokens by day" opens History on its chart.
- Tokens today: tokens against cost per category, with thinking called out.
- The provider's logo sits beside the title.

### Agents
- The tab is Sessions plus the Live card, full width, with a link to
  History → Sessions. The run history list and Busiest project are gone.

### History
- One controls row: provider, Chart or Calendar, range up to 1 year.
- Chart bars carry tooltips; the per-day tables (Cost, Tokens, quota peaks) are gone.
- Chats expand in place to show sub-agents and what each model cost.
- Quota-only providers (Antigravity) get a line chart of their windows.
- Token counts from a billion read "2.5B".

### Insights
- "Days at limit, 7 days" for every provider; the model split is scoped to today.
- Snapshots recorded, observed peak, Top project this week and the 30-day project
  list are gone.

### Settings
- **A sidebar window with six tabs:** General, Menu bar, Providers, Notifications,
  Integrations, Advanced. Every row maps onto an existing setting; Force refresh
  and Quit are gone (the popover has Quit). Old deep links still open the
  right tab.
- Providers: one row per provider with its source, status and switch, and
  "Forget last known" inline.
- The global shortcut that opened the popover is gone; the menu-bar icon and
  ⌘, in the popover remain.

### Providers
- **The Gemini CLI provider is removed.** Antigravity's Gemini windows are
  unaffected. Gemini CLI history already on disk stays and is not shown. A
  widget that was set to Gemini needs to be edited to another provider.

### Command line and MCP
- `get_sessions` prints token counts from a billion as "2.5B", as the dashboard
  does; `omelette status --json` keeps raw integers.
- The MCP server's instructions and tool descriptions say where the answers come
  from: the app's last snapshot, its age, what happens when there is none, and
  which dollars are API-list-price equivalents.

## [2.7.1] — 2026-09-25

### Time zones
- **History: a chat's days follow a system time-zone change while the app
  runs,** and agree with Activity after a relaunch in another zone (#13).
- The Claude cost cache from 2.6.5 or 2.7.0 is converted in place on the
  first launch: nothing is read again, and days and chats whose transcripts
  Claude Code has deleted keep their totals.

### Updates
- A Debug build, or one run out of a DerivedData tree, no longer checks for
  updates on its own; only the shipped app updates itself.

## [2.7.0] — 2026-09-24

### Last-known numbers
- **The status line says when a number is last known.** A provider that
  stopped reporting reads `◐ 95% (as of 14:05)`, and its "resets …" goes once
  that time has passed instead of saying "resets now" for hours.
- **`get_usage` paces against live windows.** A last-known window no longer
  tells an agent to wait for a reset; with nothing live, the advice gives the
  last reading and its time and no verdict.
- **No alerts from last-known numbers.** Threshold, pace and reset alerts
  fire only for providers that are reporting now.
- **A switched-off provider stays off.** Turning off the only provider with
  windows no longer brings its old numbers back on every refresh. When every
  provider fails, the popover says it can't refresh and dates the numbers.
- **Pay-as-you-go spend survives a failed refresh and a relaunch.** The
  week's local spend stays in the menu bar, the tile and the popover, dimmed
  like other last-known numbers.
- **Codex keeps its last numbers when it reports no limits.** An account
  that had windows and suddenly answers without them shows the old numbers
  dimmed under "Codex reported no limits"; Forget last known numbers clears
  them if the plan really changed.
- **The floating panel dims last-known numbers,** hides their pace marker
  and shows the provider's state chip.
- **The widget no longer shows sample numbers.** Before Omelette has written
  anything it says "Open Omelette"; it now learns when a provider is
  forgotten or nothing is reporting, and shows a pay-as-you-go account's
  spend.

### Costs (API list-price equivalents)
- **Turns read before the price table knew their model are priced once it does.** Codex and Grok turns counted $0 until the next launch; Claude turns priced at a family guess kept the guess across relaunches. The last 31 days, and the History chats inside them, are priced again whenever the table changes. Older days keep the dollars they were read with.
- A failed models.dev fetch is tried again after 15 minutes instead of the next day.
- A Codex rollout that shrinks, or has a shorter copy in the archive, no longer
  counts the responses it names twice. A rollout that carries only running
  counters and no response ids still is; the code says so.

### Time zones
- **"Today" and the day totals follow a time-zone change without a relaunch**, for Claude, Codex and Grok.
- Activity squares older than a month no longer go blank after a time-zone change and a relaunch, and History chats stay on their own dates.

### Quota history
- A history log that cannot be written to is left as it is, instead of being replaced by the newest record alone.
- The old `history.json` is deleted only after its records are safely in the new log.

### Status file
- A session that ends leaves `status.json` (status line, `omelette status`, `get_agents`) at once instead of at the next poll.

### Agents
- **Codex MCP setup finds its own table however it is spelled.** A header with
  a comment, a quoted name or spaces in the brackets, or a comment after the
  command (as in the README's example), read as "not installed", and Enable
  added a second table that stopped Codex from starting.
- **A finished Codex session stays finished.** A poll in the half minute after
  a turn ends no longer marks it working again, and a "working" guessed from
  the Codex log is undone once the log is quiet.
- **A resumed Codex thread shows up without hooks.** The log scan reads every
  day folder of the current month, not only the most recent ones.

### Costs
- **Local dollar figures say they are API-equivalent where they were bare:**
  the All tab's cost tile and its VoiceOver label, `omelette status`
  ("(API-equivalent)"), the status line (`≈$`), `get_sessions`, Insights, and
  the Activity cost cards and tooltips. Pay-as-you-go accounts, billed per
  token, stay unlabelled.

### Fixed — Dashboard
- **A slow provider no longer paints over the one you switched to.** Activity,
  Insights, the quota History and an open chat's breakdown drop a calculation
  that finishes after you changed provider, range or chat.
- **An open chat's breakdown keeps up with the chat.** Its by-model, sub-agent
  and by-day tables refresh with the row's totals instead of after a close and
  reopen.
- **The History header fits the smallest window.** A long subtitle wraps
  instead of pushing the tab past the edge, and the API-equivalent note under
  the Cost chart is a line of its own rather than the part that was cut off.
- **The Tokens table fits beside a wide sidebar.** Below 580 pt the two cache
  columns merge into one "Cache" column, so Cost is never clipped.
- **Chats expand from the keyboard.** A chat's name is a button: Tab to it and
  press Space. VoiceOver can press it too.
- **Provider tabs show keyboard focus** with an accent ring.

### Fixed — Floating panel
- **Pay-as-you-go spend instead of "haven't used".** An account with no limit
  window shows "Last 7 days $X"; a signed-out or stopped provider shows its own
  message.

### Fixed — Settings
- **Updates is current.** "Last check" and the "Check for updates now" button
  follow Sparkle at once instead of waiting for the next poll.

## [2.6.5] — 2026-09-24

### Fixed
- **Claude days older than a month count each reply in full.** Claude Code
  logs a reply two to four times, and a reply more than 31 days old was
  counted from its first, provisional line: a few output tokens instead of
  the real count, in the Activity days and in the chat's History totals (API
  list-price equivalents). Closes #10.
- The first launch after this update re-reads the Claude Code transcripts
  still on disk once and rebuilds the days and chats they cover. Days and
  History chats older than those transcripts (30 days by default) stay, with
  their previous, lower totals.
- **Enterprise spend shows again.** With an Admin API key, the Anthropic
  Enterprise row expected the cost report's amounts in a shape the API does
  not send, so it showed "Decoding failed" instead of the week's spend. The
  amounts are now read as sent, in cents, and shown in dollars. Closes #11.
- **A huge `limit` no longer stops the MCP server.** `get_sessions` with a
  limit too large for a whole number, or infinity or NaN, crashed
  `omelette mcp`. Such a limit is now clamped to 1–15, or falls back to 10.
  Closes #12.

## [2.6.4] — 2026-09-24

### Fixed
- **Dashboard text upside down, third round.** The trigger was never sleep: a
  closed dashboard window is only hidden, kept updating in the background, and
  on macOS 27.0 any text created while it was hidden came back flipped. The
  dashboard now ignores updates while it is off screen and rebuilds itself
  when it shows again, which also covers sleep and the lock screen.

## [2.6.3] — 2026-09-21

### Fixed
- **Dashboard text after a screen lock, second attempt.** 2.6.2 rebuilt the
  detail column while the lock screen was still up, which is too early on
  macOS 27.0; the column is now rebuilt on the first refresh after the Mac is
  awake and unlocked, the point at which switching tabs was known to cure it.

## [2.6.2] — 2026-09-20

### Fixed
- **Dashboard text no longer comes back upside down after sleep.** On macOS 27.0
  the selectable text in the detail column was flipped when the Mac woke until a
  provider switch redrew it; the dashboard now redraws the column itself once
  the screens are awake.

## [2.6.1] — 2026-09-17

### Added
- Text in the Dashboard and the popover can be selected and copied. Closes #9.

### Fixed
- **Activity reaches back a year.** The 30-day, 90-day and one-year cards and
  the heat map count every day the CLIs' logs still hold, for Claude Code,
  Codex and Grok — "Last year" could never exceed "Last 90 days" before, and
  three quarters of the grid was always empty. Each card now counts whole
  calendar days, so the boundary day is no longer dropped. Closes #7.
- The first launch after this update re-reads Claude Code's transcripts once,
  to fill in the days the old 90-day window skipped.
- **Clicking an agent that runs inside tmux jumps to its pane.** The terminal
  attached to that tmux session comes forward and the session, window and pane
  are selected; before, the click opened the project folder in Finder, because
  the search for the terminal ends at the tmux server. Terminal and iTerm2 also
  select the right tab. A tmux nobody is attached to still opens the folder.
  Closes #8.

## [2.6.0] — 2026-09-11

### Added
- **By model.** An expanded chat in History → Sessions lists what each model
  cost, with the effort level beside the model name, for Claude Code and Codex.
  Closes #3.
- The status-line installer now writes `refreshInterval: 60`, so the countdown
  keeps ticking while a session idles; an entry installed by an older version
  offers Update. The README snippet carries the key too.

### Fixed
- The chat list in History → Sessions has a header row naming its columns.
- The chat list decides once whether it is wide or narrow, so the header and
  the rows always agree, and a long chat title yields before the numbers do.

This release ends the feature work for a month: 2.6.x fixes bugs reported in issues.

## [2.5.1] — 2026-09-10

### Added
- **The status line opens with the model and its context window**: `Fable [####------] 42%`
  in front of Omelette's numbers, read from the session JSON Claude Code pipes in,
  coloured green / yellow / red as the context fills. `--no-color` drops the escape codes.
- Settings shows a GitHub row under the version, so the link is everywhere the version is.
- README and the Settings caption say how to add the status line by hand.

## [2.5.0] — 2026-09-10

### Added
- **Sessions in History.** The dashboard's History tab gets a third mode
  alongside Cost and Tokens: your last 10 chats plus the 5 most expensive,
  for Claude Code and Codex, each expandable to its input/output/cache
  split, the sub-agents it launched, and a per-day breakdown. "Show all"
  reveals every chat with a Recent / Cost sort.
- **`get_sessions`**, a third MCP tool, lists the same recent chats with
  their tokens, cost and sub-agent count. `omelette status --json` now
  carries them too.
- Spend-limit and extra-usage providers show both dollar amounts under the
  ring ("$431 of $1,500") on the dashboard hero and the All-tab tile, not
  just a bare percentage.
- The app version now links to the GitHub page from the popover footer and
  the dashboard sidebar, not only from Settings.
- **Show remaining instead of used.** A switch in Settings → General turns
  every ring, bar and percent around, widgets and CLI included.

### Changed
- **All-tab tiles lead with the 5-hour session window** instead of
  whichever window is most constrained that day, matching the provider
  tab; the weekly window keeps the second line.
- **The cost tile shows today's spend first**, with the 7-day total and
  the per-provider split underneath.
- **Codex accounting now counts compaction calls.** Its cumulative counter
  never included them (7% of a session here); billing now comes from each
  response's own record when a rollout writes one, so compaction is
  counted exactly once. `~/.codex/archived_sessions` is scanned too.
- In Claude Code's logs, a sub-agent's spend is now attributed to the
  project that launched it, instead of a bare "subagents" project.

## [2.4.1] — 2026-09-06

### Added
- **`omelette` in your terminal.** A small companion tool ships inside the app:
  `omelette status` (every provider's windows with exact reset times, today's and
  this week's cost, what your agents are doing; `--json` for scripts) and
  `omelette statusline` for Claude Code's status bar. Settings → General →
  Command line puts it on your PATH and installs the status line with one click.
- **An MCP server for your agents.** `omelette mcp` answers `get_usage` and
  `get_agents` over stdio, so Claude Code and Codex can ask what your limits are
  before starting something expensive. One-click install into `~/.claude.json`
  and `~/.codex/config.toml`, or add it by hand (the README shows how).
- **Exact reset times** next to every countdown: "resets in 1h 40m (13:00)",
  "Thu 14:15" later in the week.
- **cmux** is recognised as a terminal, and a click on a session lands on its
  exact tab.
- **Forget last known numbers** per provider, in Settings → Providers.

### Changed
- **Token accounting, corrected.** Claude Code writes a response several times as
  it streams; the first copy carries provisional counts and the last the final
  ones. Omelette kept the first, which undercounted output and thinking tokens
  (six-fold in subagent transcripts on the author's Mac). The final record now
  wins, the cost cache is rebuilt once. Codex cache writes are subtracted from
  ordinary input and priced (1.25× for GPT-5.6 and later), Grok's reasoning
  tokens are read, and the offline price table matches models.dev.
- Dollar figures from local logs say what they are: API-equivalent, not your
  subscription bill.
- CodexBarCore is back on upstream main; the temporary fork is gone.

### Fixed
- A session whose terminal tab was closed no longer lingers as a ghost: five
  quiet minutes with no process on its tty and it is archived.
- Antigravity that is installed but not answering (a stale pid file, a port with
  nobody behind it) shows the grey "Not running" chip with last-known numbers
  instead of a red "Error".
- The Gemini tile no longer tells you to enable "CodexBar's Antigravity provider".

## [2.4.0] — 2026-09-06

### Added
- **Codex approvals through Omelette.** Settings → Agents installs seven hooks into
  `~/.codex/hooks.json`; after a one-time `/hooks` in Codex to trust them, a Codex
  permission request shows up with Allow / Deny like a Claude Code one, and Codex
  sessions get live tool activity. The trust status is read back from `config.toml`.
- **Questions and plans as "needs you".** An `AskUserQuestion` or a plan waiting for
  approval shows the question text and its options (or the plan's first lines) in
  the banner and the row; a click goes to the terminal to answer.
- **Last known numbers.** A provider that isn't running or is signed out keeps its
  last good reading, dimmed, with "· as of 14:05" on the chip — on the All tab, in
  the popover, the dashboard, the menu bar and the widgets — and it survives a
  relaunch. Antigravity is asked over its web API before it is called not running.
- An update check runs in the background when the dashboard or the popover opens
  (at most once an hour).

### Changed
- **Permission requests read like a sentence.** The banner says
  "<project> · Claude Code" / "Wants to run Bash", then the command's own
  description first and the command under it; MCP tools read "Notion: create page".
  The row gets a chevron that opens the full text (a truncated one says so).
- Status chips ("Installed", "Not running") have a white label on a tinted
  capsule on macOS 26 — they used to be the same colour as their background.

### Fixed
- A held permission's text can no longer be replaced by another tool's event, and an
  idle prompt no longer dismisses an open question.
- `config.toml` trust tables with CRLF, comments or quoted keys are read correctly.
- Last-known data is written again after a failed write, and a changed account label
  is noticed.

## [2.3.1] — 2026-09-06

### Fixed
- **The dashboard could grow past the screen edge.** History's header (provider
  row, Cost / Tokens switch and range picker) was wider than the window, so the
  window stretched off-screen and the title collapsed. The header now picks the
  widest layout that fits the window: one row, the title with its controls over
  the provider row, or three rows near the minimum width.
- Codex daily cost by model family no longer lumps every OpenAI model into
  "other": `gpt-5`, `gpt-5-codex`, `gpt-4o`, `o3` and friends each get a line of
  their own.
- A Codex `token_count` written before the session's first `turn_context` is
  kept and attributed to that turn's model instead of being dropped.

## [2.3.0] — 2026-09-05

### Added
- **Token breakdown in the dashboard.** Overview gets a "Tokens today" card that
  splits the day into input, output, cache read and cache write (with "of which
  thinking" under output and the share of context that came from cache), and
  History gets a Cost / Tokens switch: the Tokens mode stacks the same categories
  per day and adds them as table columns. Claude and Codex show dollars per
  category; the Grok CLI prices a whole turn, so it shows tokens only.
- **Codex now has the full dashboard.** Its session logs are read per turn, so
  History, Insights and the project and model rankings work for Codex the way
  they do for Claude and Grok. The popover's today / 7-day figures are unchanged.
- **One-click provider row.** The dashboard header's provider drop-down is now a
  row of icon-and-name buttons.

### Changed
- The Claude cost cache changed shape (it now keeps the token split per day), so
  the first launch after updating re-reads the session logs once. Nothing is
  lost; it just takes a little longer.

## [2.2.3] — 2026-09-03

### Fixed
- **Codex showed as signed out with Codex CLI 0.149 and newer.** The CLI dropped
  the `untrusted` approval policy that the usage probe passed on its command
  line, so the probe died before saying hello. The probe no longer passes an
  approval policy at all (it only reads rate limits). The fix lives in a small
  fork of CodexBarCore pinned by the app until the next upstream bump.
- A minimised or hidden terminal (or one on another Space) now counts as "not in
  front": macOS still calls it the frontmost app, so a permission request used to
  go straight back to a terminal you could not see. While a request is held,
  Omelette re-checks once a second and releases it the moment the terminal
  becomes visible again.
- Opening the popover no longer forces a fresh poll if the last one is under ten
  seconds old, and it now respects a server `Retry-After`. Opening it a few times
  in a row could drive Anthropic's usage endpoint into a burst of 429s.

## [2.2.2] — 2026-09-03

### Changed
- **Install this one by hand.** The project moved to `github.com/adxd-og/usage-checker`
  and its update feed to `adxd-og.github.io`; GitHub does not redirect the old feed
  address, so builds up to 2.2.1 can no longer see new versions. Download the DMG
  once — from 2.2.2 on, automatic updates work again.

## [2.2.1] — 2026-09-03

### Fixed
- The `omelette-hook` helper retries its wait when a signal interrupts it during
  the decision window (a stop/continue of the terminal's process group, say).
  It could otherwise give up and hand the prompt back to the terminal while
  Omelette still showed **Allow** / **Deny**.

## [2.2.0] — 2026-09-02

### Added
- **Approve or deny Claude Code from Omelette.** When a session asks permission
  and the terminal running it isn't the app you're looking at, the notification
  carries **Allow** and **Deny**, and so does that session's row in the popover.
  When the terminal *is* in front, nothing changes: Claude Code asks where it
  always has.
- Held requests are answered at most once, expire after two minutes, live only in
  memory, and are released to the terminal untouched on any timeout, quit,
  disconnect or malformed reply — Omelette never allows anything by itself.
- Settings → Agents has a switch for it, with counts of the requests pending,
  answered, expired and released to the terminal.

### Changed
- The `PermissionRequest` hook now waits up to 150 seconds instead of 5, so there
  is time to answer. Settings → Agents will say **Installed — older than this
  build** once; one **Update** click rewrites the entry.

## [2.1.0] — 2026-09-02

### Added
- **An Agents tab in the dashboard.** Live sessions and the run history the app
  has been recording since 2.0.0: a summary strip (sessions, agent time,
  approval requests, busiest project) over the range you pick, the live list, and
  finished sessions grouped by day with their project, start time, duration
  and turns. Filter by source — All · Claude ·
  Codex.
- The agent run history is trimmed to the last 90 days once per launch, so
  `agent-sessions.jsonl` can't grow without a bound.

### Changed
- The dashboard, Settings, the welcome tour, the floating window and the desktop
  widgets are drawn with the design system the popover got in 2.0.0 — the same
  ring gauges, bars, section headers, status chips and battery colours. The
  widgets now share the app's ring and bar code instead of keeping their own.
- The floating window shows the leading window as a ring with the next two under
  it, and how many agent sessions are running — amber when one needs you.
- The dashboard remembers its last tab, and on the Agents tab ⌘1 · ⌘2 · ⌘3 switch
  the All · Claude · Codex source filter.
- Cost accounting keeps a cache on disk (`cost-cache-claude-v1.json` in
  Application Support): relaunching no longer re-reads every Claude Code
  transcript before the $ figures appear, and the minute poll opens only files
  that changed.

## [2.0.0] — 2026-09-02

### Added
- **Agent Overview.** The popover lists your live Claude Code and Codex
  sessions — grouped *Needs you / Working / Done / Idle* on the All tab, flat
  on a provider tab — with the project, what the agent is doing, and how long
  it has been in that state. Clicking a row brings its terminal tab back to
  the front (Terminal.app and iTerm2 select the exact tab; other hosts are
  activated; sessions without a host open their folder in Finder).
- A menu-bar **agents pill**: grey with the session count when quiet, blue
  while agents work, amber "N needs you" when one waits for approval. Toggle
  in Settings → Agents.
- **Notifications** when a session needs your approval (with an **Open**
  action, replaces rather than stacks, withdrawn once you answer; ignores
  quiet hours by default) and, opt-in, when a turn finishes.
- **Settings → Agents**: one-click install/remove of the Claude Code hooks in
  `~/.claude/settings.json` and the Codex `notify` line in `~/.codex/config.toml`,
  with the exact JSON/TOML shown first, foreign entries preserved, a one-time
  `.omelette-backup`, a conflict state when another tool owns Codex's `notify`,
  and diagnostics (socket, helper version, events received/dropped, last event).
  The welcome tour gained one optional card for the same switch.
- Without hooks, sessions are still listed from the CLIs' own logs (marked
  "≈", never "needs you"); hook data wins once installed. If Claude Code is on
  the machine and the hooks are not, the popover offers them once (Enable /
  Not now) and a single notification does the same at launch; nothing is
  written without a click.
- A tiny `omelette-hook` helper ships inside the app and talks to it over a
  local Unix socket (0600, 64 KB cap). It sends only session id, tool name, a
  truncated tool summary, folder and host process info — never prompts or
  file contents — and always exits 0 within 0.8 s, so agents never wait on it.
- Finished sessions are summarised to `agent-sessions.jsonl` (project, start,
  end, turns, approvals) for the upcoming dashboard history.

### Changed
- New popover: an **All** tab with a tile per provider (ring for the leading
  window, bar for the weekly, plan) and a 7-day cost tile; provider tabs with a
  large ring for the most-constrained window, the other session window as a
  row, weekly windows as rings, extra usage and cost rows. `All` is the default
  tab. With more than four providers the segments go icon-only.
- Design system (`UI/DesignSystem/`): tokens, ring gauge with pace marker,
  segmented control, tiles, hero, section headers, chips.
- Usage colours are now battery-style everywhere — popover, dashboard, menu-bar
  pills and the desktop widgets: green while comfortable, amber from 70 %, red
  from 90 % (was accent blue below 70 %).

### Internal
- `WindowRanking` and `BurnVerdict` extracted from the popover and unit-tested.

## [1.13.1] — 2026-08-31

### Fixed
- Claude went signed-out roughly once per token lifetime and only came back after
  pressing "Request keychain access now". A keychain ACL trusts *binaries*, so the
  rename to Omelette dropped the app off `Claude Code-credentials`' trust list: with
  the prompt suppressed (1.12.0's silent keychain) its background read could only ever
  fail, leaving the app's own cache as the sole source and nothing able to refresh it.
  The item's ACL does trust `/usr/bin/security` — the tool Claude Code writes it with —
  so the read is now delegated there when the direct one fails, guarded by an ACL
  preflight so an untrusted `security` is never invoked and can't raise a panel.

## [1.13.0] — 2026-08-28

### Added
- **Quota over time for providers without a cost log.** Antigravity and
  Gemini keep no local token log and bill by subscription, so a dollar figure
  can't exist for them — but consumption can. Their dashboard tabs now chart
  the quota history the app has been recording since 1.12.0:
  - **History** — one line per window on a fixed 0–100% axis (rescaling would
    hide the headroom), binned by time keeping each bin's *peak*, plus a table
    of daily peaks.
  - **Activity** — a day grid coloured by the day's peak utilization; a day
    the app wasn't running is shown as unobserved, not as 0%.
  - **Insights** — days at capacity (≥95%: providers round and stop updating
    at the cap), average daily peak, busiest day, today's peak, and average
    daily *consumption* — the sum of positive increments, so a window driven
    to 60% twice counts as 120% spent, taken over the largest window only so
    a session window and the weekly it rolls into aren't billed twice.
  History-only windows (ones the provider has stopped reporting) keep their
  line, end early, and never colour the grid. 24 new tests (200 total).

### Changed
- The "no cost log" note for such providers now reads "Quota over time is
  charted instead" and sits as a footnote beside the chart.

## [1.12.1] — 2026-08-28

Patch from a five-part external code review of 1.12.0 (keychain, aggregators,
notifier, dashboard, test quality), every finding verified against the code
before being fixed and several refuted. Tests: 96 → 176.

### Fixed
- **Keychain writes are gated like reads.** `save()`/`clear()` on the
  credentials cache checked nothing; with a locked login keychain and a
  `~/.claude/.credentials.json` present, a background poll could still raise
  the password panel through the cache *write*. A user who clicks Deny on the
  interactive dialog now gets the permission message, not "status -128".
- **A 401 can't replace the cache with an older token.** The renewal read
  after a 401 accepted whatever Claude Code's sources held — a stale
  credentials file could overwrite the newer cached token.
- **Burn rate survives a session reset.** The prediction used the first and
  last points of the 30-minute lookback; after a reset (92% → 4% → 38%) the
  delta was negative and "burning fast" stayed silent for up to half an hour —
  exactly when it matters. The rate is now measured on the window that is open
  now. Staleness is also reachable again (10 minutes), and the minimum legal
  30-second spacing between points counts.
- **Threshold alerts don't re-fire on a rounding wobble** (80 → 79 → 80). The
  fired level clears only after usage drops a few points below the threshold.
- **Claude Code's last log line is never lost.** The Claude aggregator marked
  a partially written last line as consumed; it now advances only past the
  last newline (as the Grok aggregator already did). A line whose timestamp
  can't be parsed is dropped instead of being billed as "now".
- **Grok costs: `costUsdTicks: 0` means unpriced, not free**, negative token
  counts are clamped, and a turn total larger than its per-model split is no
  longer silently discarded.
- **Dashboard selection can't paint one provider's costs under another's
  title.** Switching providers mid-scan discarded nothing; a refresh started
  for the previous selection could publish after the switch. Refreshes now
  carry the service and generation they were started for.
- **A Grok-only user is no longer stuck on Claude in the dashboard**, and a
  provider disabled in Settings is no longer selectable there. The popover's
  burn-rate verdict follows the popover's own tab, not the dashboard's.
- **Reset all settings also resets** the dashboard and popover selections,
  the peek shortcut, remembered alert levels, and Launch at Login.
- **The last visible provider can't be hidden from the menu bar.**
- **Unfunded dollar pools no longer appear as windows.** The usage payload
  carries codenamed pools (`nimbus_quill` and friends) with dollar fields;
  one of them reported `utilization: 0` and showed up as a 0% window. A pool
  renders only when it has a limit. The daily-summary day key is a local
  calendar day (the GMT rendering was fragile across timezone changes).

### Changed
- Test suite hardened per the review: a tautological test removed, two
  coincidental fixtures replaced with ones where the alternatives disagree,
  `NotNil` assertions replaced with exact values, boundary and guard cases
  added for pacing, burn rate, payload decoding, history, pricing parse, and
  the notifier; new `UsageSnapshot` tests for the headline rule. Every group
  mutation-checked.

## [1.12.0] — 2026-08-28

The keychain release. The permission dialog that came back every few hours
was never the ACL reset the code assumed — Claude Code *updates* its item and
has since April. Two other things were prompting, and this release measures
rather than guesses: what actually silences a background keychain read on
macOS 26, and what can't be silenced at all (a locked login keychain — so we
stop asking). Also the first unit-test suite: 96 tests, each group verified to
go red when its logic is broken.

### Fixed
- **Background polling never shows a keychain dialog.** Every background read
  runs with keychain UI disabled at the process level and is skipped outright
  while the login keychain is locked. `LAContext.interactionNotAllowed` and
  `kSecUseAuthenticationUIFail` — the previous approach, and CodexBar's — were
  measured to still raise the legacy Allow/Deny panel; they stay as a
  belt-and-braces layer, but the guarantee comes from
  `SecKeychainSetUserInteractionAllowed`. The only reads allowed to prompt are
  the onboarding **Grant access** button and Settings → **Request keychain
  access now**.
- **Omelette no longer refreshes the Anthropic token itself.** Claude Code
  rotates its refresh token, so a refresh from a second app either stole the
  CLI's session or lost the race and killed ours — that race, not an ACL, was
  the "every ~8 hours" cadence. Credentials are now read-only: own cache →
  `~/.claude/.credentials.json` → silent probe of Claude Code's item. A 401 no
  longer clears the cache (on machines without the credentials file it was the
  only copy), it re-reads Claude Code's sources once and otherwise shows a
  signed-out state with a hint to run `claude`.
- **Gemini's threshold notifications fire.** Providers whose every window is
  model-scoped (Gemini's daily Pro/Flash quotas) had nothing left to alert on
  after the model-scoped filter; those windows are now watchable when they're
  all a provider has.
- **Gemini's pace indicator is right.** Window length is carried in the model
  (from CodexBarCore's `windowMinutes`) instead of being inferred as "weekly"
  for every model-scoped window; Gemini's are daily.
- **Threshold alerts don't replay after a restart.** Fired levels persist.
- **Pay-as-you-go accounts appear in the widget** — a spend limit renders as a
  window, and a windowless account shows its 7-day CLI spend instead of being
  filtered out entirely.
- **A 401 response body never reaches the UI.** Error text is a short status
  description; the body goes to the log only.
- **Reset all settings resets all settings** — providers, budget, menu bar
  options, session alerts and onboarding included, behind a confirmation. A
  single `SettingsStore.Defaults` is the source of truth for every default.
- Settings → Account describes each provider in plain words ("Session 42% ·
  Week 18%") instead of "N buckets". Onboarding and Settings no longer promise
  off-peak reminders that didn't exist. README no longer claims the keychain
  dialog appears exactly once.
- `signing.xcconfig.example` now produces a notarizable build
  (`ENABLE_HARDENED_RUNTIME` + `OTHER_CODE_SIGN_FLAGS`), and `project.yml` no
  longer sets a project-level `ENABLE_HARDENED_RUNTIME = NO` that outranked the
  xcconfig.

### Added
- **Session-timing alerts.** "Burning fast" fires when, at the current pace,
  the session window hits 100% *before* it resets — a fast pace that resets in
  time is deliberately silent. "Resets in N min" fires in the last 15 minutes
  of a window you're already pressed against. Each nudges once per window;
  lead time is configurable in Settings → Notifications.
- **"Current session window" in Insights** — what ran while the open session
  window filled: cost, turns, models and projects from the CLI logs. Honest
  about its limits: when the log shows nothing, it says the usage came from
  elsewhere (the Claude apps, another machine) rather than implying nothing
  happened.
- **Grok costs in the dashboard.** A new incremental aggregator reads the Grok
  CLI's session logs (`~/.grok/sessions`), using the CLI's own `costUsdTicks`
  as the cost — no price table involved — with per-model and per-project
  breakdowns. Cold scan of 400 MB of logs: 0.66 s; subsequent polls: 0.04 s.
  The popover gains a "Last 7 days" row for Grok.
- **Dashboard and floating window for every provider.** History is recorded
  for each provider (old records read as Claude), with a service picker in the
  dashboard header. Where a provider has no local cost log — Antigravity keeps
  none, Codex's logs give only totals — the dashboard says exactly that instead
  of a generic "Claude only".
- **Menu bar options** — choose which providers occupy the menu bar, and
  whether the percentage shows always, never, or only with a single provider.
- **Global "peek at usage" shortcut** (Settings → General), via
  KeyboardShortcuts. Unset by default.
- **models.dev pricing now covers xAI and Google** models, alongside Anthropic
  and OpenAI. Models without a published price (image/video) are skipped;
  models known only to models.dev keep a readable display name.
- **Unit-test target** (`UsageTrackerTests`, XCTest, 96 tests): pacing and
  burn-rate rules, both log aggregators on fixture logs, the Claude usage
  payload decoder, notifier bucket selection, window lengths, history
  round-trips and per-service throttling, settings reset, error descriptions,
  pricing parse. The app's launch side effects are gated off under XCTest.

### Changed
- Onboarding asks for keychain access with an explicit **Grant access** button
  and shows whether it was granted — since background polling never prompts,
  the dialog has to be requested.
- User-Agent for the usage endpoint tracks the current Claude Code release.
- The unused `writeBack` into Claude Code's keychain item and the
  `OAuthRefreshClient` are gone.

## [1.11.0] — 2026-08-04

Performance release: an Opus 5 audit of a 4.8-day-uptime process (4.75% constant
CPU, 1.34 GB peak memory) traced every hot spot; all of them are fixed here.
Verified against the previous code on real logs — every cost figure matches to
the cent, first-scan peak memory drops from 1134 MB to 302 MB.

### Fixed
- **Menu bar no longer redraws twice a second forever.** The critical-state
  pulse animation drove a continuous redraw loop even in the normal state, for
  every visible provider — the main source of the constant CPU burn. The
  animation timeline now exists only while a window is actually ≥95%.
- **History no longer rewrites the whole file every minute.** Usage history is
  now an append-only JSONL log (~300 bytes per poll instead of re-serializing
  megabytes — about 9.5 GB of disk writes per day at 90 days of history).
  Existing `history.json` migrates automatically; the migration is
  rollback-safe (an older build's file, being a complete rewrite, supersedes
  the log when it's newer).
- **First scan of Claude Code logs no longer spikes memory past 1 GB.** Session
  files are parsed and folded one at a time; turns older than a month collapse
  into per-day aggregates instead of being held forever; the dedup set keeps
  8-byte hashes instead of id strings.
- **The poll path stopped hauling the full history array onto the main actor
  every minute.** Burn rate reads only the last half hour from the store; the
  dashboard loads the full history only while its window is open (and now
  refreshes live while it is).
- **Polling pauses during sleep and screen lock** — no more waking CLI
  subprocesses to update a menu bar nobody can see — and refreshes immediately
  on wake/unlock.
- **Changing the refresh interval applies immediately** instead of after the
  old interval elapsed one last time.
- **Codex session parsing is incremental**: the active session file has only
  its new tail read on each poll (carrying the cumulative-counter baseline),
  and cache entries for files that aged out of the window are evicted.
- Removed a redundant 10-second tooltip timer (the snapshot notification
  already covers it); narrowed the popover header's clock tick to the
  "Updated Xs ago" text; Insights recompute off the main thread only when
  their inputs change; model-pricing normalization and project-name resolution
  are memoized off the per-turn hot path.

## [1.10.0] — 2026-07-13

### Added
- **Provider tabs in the popover.** One provider on screen at a time, switched
  by a row of brand-logo tabs with battery-style status dots — no more
  stacking every card. The selection is remembered; with a single provider
  enabled the popover looks exactly as before, and the hero ring now speaks
  for the selected provider in multi-provider mode.

### Changed
- **Model-scoped windows inform, never drive.** "Fable only" / "Opus only"
  caps keep their card row but no longer move the menu-bar percent, the hero
  ring, tab dots, the widget ring, or threshold notifications — the all-models
  weekly is "the" limit.

## [1.9.0] — 2026-07-13

### Added
- **Model-scoped Claude limits (Fable).** The usage endpoint's new `limits`
  array is now parsed, so model-scoped weekly windows — like Fable's cap —
  appear as their own rows, drive the menu-bar headline when they're the
  binding limit, and flow into the widget and history. Windows appear and
  disappear with the server payload; the next scoped model needs no app
  update.

## [1.8.1] — 2026-07-12

### Changed
- **Provider cards show real brand logos.** The popover, Settings list, and
  desktop widget now render each provider's monochrome logo (Claude, Codex,
  Gemini, Antigravity, Grok) instead of generic system symbols. Logos are
  tinted like the old icons and fall back to a system symbol for entries
  without one (e.g. the Anthropic admin card).

## [1.8.0] — 2026-07-12

### Added
- **Grok (xAI) usage tracking.** A new provider card shows billing-period
  credit usage from the local Grok CLI (`grok agent stdio` RPC), falling back
  to grok.com web billing when the CLI is unavailable. Includes a Settings
  toggle (on by default when the Grok CLI is signed in), a sign-in recovery
  popover (`grok login` + dashboard link), and Grok as a selectable provider
  in the desktop widget.

## [1.7.7] — 2026-07-11

### Changed
- **The popover header shows the app icon** (with several providers) instead
  of a generic gauge symbol.
- **The menu bar tooltip covers every provider** — it was hardcoded to Claude;
  now each provider with data gets its own block, plus the $ figure for
  pay-as-you-go.

## [1.7.6] — 2026-07-11

### Changed
- **The Dashboard now says "Claude data only".** Its charts are built from
  Claude usage history and Claude Code session logs; the sidebar badge makes
  that honest instead of implying every provider is included.

## [1.7.5] — 2026-07-11

### Fixed
- **Re-enabling a provider brings it back immediately.** A user-initiated
  refresh (provider toggles, Refresh buttons, keychain button) was silently
  dropped when a poll was already in flight or a 429 backoff was active — the
  provider then stayed hidden until the next timer tick, which with a 5-minute
  interval felt like forever. User requests now coalesce into a guaranteed
  follow-up poll and bypass the backoff; the timer still honors Retry-After.
- The keychain-access button status no longer claims "refreshing…" forever —
  it confirms and clears itself.

## [1.7.4] — 2026-07-11

### Changed
- **The popover hero ring shows only for a single provider.** With several
  providers the big percentage was anonymous (whose 33%?); the header now
  stays neutral and the per-provider sections carry the numbers — same rule
  the menu bar pills follow since 1.7.2.
- **Welcome tour refreshed.** The real omelette app icon instead of the old
  drawn placeholder, the keychain page mentions the "Request keychain access
  now" fallback button, and the final page notes that updates install
  themselves.

## [1.7.3] — 2026-07-11

### Added
- **Settings → Account → "Request keychain access now".** Shows the macOS
  dialog for the Claude Code-credentials item immediately, skipping the
  hourly retry limit — the cure for a fresh install stuck on errors until
  the next automatic prompt.

## [1.7.2] — 2026-07-11

### Changed
- **Quieter menu bar with several providers.** When more than one provider is
  shown, the pills drop their numbers and keep just the colored bars; a lone
  provider still shows its percent. (The number is that provider's hottest
  real window — session, weekly or spend limit; promo pools don't count.)

## [1.7.1] — 2026-07-11

### Added
- **Auto-updates via Sparkle are live.** The app now ships with the EdDSA
  public key and checks the appcast feed (GitHub Pages, `docs/appcast.xml`)
  automatically; each release DMG is signed with the private key from the
  release Mac's keychain (`scripts/update_appcast.sh`). Builds prior to this
  one must update by hand one last time.
- Settings → Updates now shows the app version and build number.

## [1.7.0] — 2026-07-11

### Changed
- **A face to match the name: new app icon.** A sunny-side-up egg whose yolk
  wears a progress ring — cut to Apple's 824/1024 icon grid at every size.
  Generated with Gemini (Antigravity), masked and sliced locally; the source
  artwork lives in `Design/`.
- **README hero banner** in the style of Dalí's "The Persistence of Memory":
  melting fried-egg gauges over bare branches — usage limits melt away too.

## [1.6.1] — 2026-07-11

### Fixed
- **Smooth migration from Usage Checker.** The credential cache heals itself
  after the app rename: no stray permission dialogs for the app's own cache,
  and the first successful fetch re-owns it. The one legitimate dialog left is
  the familiar "access Claude Code-credentials" — click Always Allow once.
- **A failing provider keeps its last-good data on screen.** A transient error
  (e.g. a rate-limited usage endpoint) used to replace the provider's bars with
  a bare "Error" tile; now the numbers stay and the badge says what's wrong.
- Codex free-plan windows span ~30 days and are now labeled "Monthly", not
  "Weekly".

## [1.6.0] — 2026-07-11

### Changed
- **Usage Checker is now Omelette 🍳** — named after Anthropic's internal
  codename for Claude Design that we found in their usage API. The app file is
  now `Omelette.app` (delete the old `UsageChecker.app` when upgrading);
  settings, history, keychain access and widgets carry over automatically.
- **Promotional quota pools no longer drive the headline.** A free promo
  window at 91% was winning the hero header, menu-bar percent and widget ring
  while the real constraint (the Enterprise spend limit at 78%) sat below.
  Promo windows keep their row but are informational; the spend limit now
  competes for the headline and fires 80/95% threshold notifications.

## [1.5.0] — 2026-07-11

### Added
- **Pay-as-you-go mode.** Accounts without session/weekly windows (Enterprise
  API billing) now get a "$X" menu-bar pill with the local 7-day CLI spend, and
  an optional weekly budget (Settings → Account) that turns spend into a
  percentage — bars, the hero header and 80/95% notifications work off it.

### Fixed
- **Spend limit was shown 100× too large.** The usage API reports extra-usage
  credits in cents; an Enterprise limit of "$156.40 of $200" displayed as
  "$15640.00 / $20000". Now shown correctly, with grouped thousands.
- The block is labeled "Spend limit" on Enterprise/Team plans (matching
  Claude's own UI) and "Extra usage credits" on subscription plans.
- Windows named with Anthropic's internal codename now display properly:
  "Omelette Promotional" → "Claude Design Promotional".

## [1.4.0] — 2026-07-10

### Added
- **Codex CLI cost accounting.** The Codex section in the popover now shows
  "Last 7 days $X", computed locally from `~/.codex/sessions` logs: per-turn
  token deltas are attributed to the model in use and priced at API rates
  (cached input bills at the cache-read rate; OpenAI doesn't bill cache writes).
- **Live model pricing from models.dev.** Claude and OpenAI rates (61 models)
  load from the public models.dev dataset — refreshed daily, cached on disk —
  so a newly launched model prices correctly without an app update. The
  hand-verified built-in table remains the offline fallback.

### Notes
- Antigravity/Gemini expose only quota percentages locally (no token logs),
  so dollar accounting isn't possible for them.

## [1.3.0] — 2026-07-10

### Added
- **Multi-provider desktop widgets.** The widget is now provider-configurable:
  right-click → Edit Widget → Provider to pick Claude, Codex, Gemini, or
  Antigravity — add several small widgets side by side, one per provider.
  A new **"All providers"** large widget shows every connected provider's
  session window and busiest limits at a glance. Existing widget placements
  keep working (they default to Claude).

### Removed
- The expired promo banners (+50% weekly limits; Fable 5 inclusion) and the
  announcements mechanism behind them.

## [1.2.0] — 2026-07-10

### Added
- **Multi-provider usage tracking.** Alongside Claude, the widget can now show:
  - **Codex (OpenAI)** — session and weekly limits from the local Codex CLI
    (requires ChatGPT sign-in; API-key auth doesn't expose limits).
  - **Antigravity** — "Gemini models" and "Claude & GPT models" pool quotas
    (weekly + 5-hour) read from a running Antigravity app, `agy` CLI, or IDE.
    This is the Gemini-quota path for personal Google accounts after the
    June 2026 Gemini CLI OAuth shutdown.
  - **Gemini CLI** — daily Pro / Flash / Flash Lite quotas, for accounts the
    OAuth shutdown didn't affect.
  Each provider has a toggle in Settings → General → Providers, enabled
  automatically when the corresponding tool is detected on the machine.
  Provider fetching is powered by CodexBarCore from
  [steipete/CodexBar](https://github.com/steipete/CodexBar) (MIT).

### Changed
- The state badge in the popover ("Sign in", "Not running") is now a button:
  clicking it explains what's wrong and offers the exact sign-in command with
  a Copy button, or launches Antigravity directly.

## [1.1.1] — 2026-07-10

### Fixed
- **No more keychain permission prompt every ~8 hours.** Claude Code re-creates its
  keychain item on every token refresh, which reset the ACL and re-triggered the
  macOS prompt. The app now caches credentials in its own keychain item (reading
  your own item never prompts), refreshes the access token itself, and only probes
  Claude Code's item silently in the background (plus the `~/.claude/.credentials.json`
  file as a prompt-free source). The interactive prompt remains only for first
  launch / re-login, and is rate-limited to once per hour.

## [1.1.0] — 2026-06-10

### Changed
- **Apple-native redesign across the app.** Flat battery-style bars (solid status
  color, no gradients or glows), semantic system typography, System-Settings-style
  cards with continuous corners, system-material backgrounds for the floating
  window and desktop widget (the widget finally looks right in light mode), and
  Reduce Motion is honored by the menu-bar critical pulse.
- **Popover answers "am I OK?" at a glance.** The header is now a hero status:
  a ring gauge of the most-constrained window, a plain-words verdict ("On track",
  "Running hot", "Almost at the limit"), which window binds, and when it resets.
- **Burn-rate moved next to the session bar** and now gives a verdict instead of
  a raw number: "At this pace, limit in ~1h 20m" when you'll hit the wall before
  the reset, or "you won't hit the limit before reset" when you're safe.
- **Pace tick on every usage bar** (popover, dashboard, floating window): a small
  marker shows how much of the window has elapsed, so 60% used reads as fine late
  in the window and as trouble early in it.
- Untouched weekly windows are folded behind a "N unused windows" disclosure in
  the popover instead of stacking zero-percent bars.
- Floating mini window's second row now shows the most-constrained weekly window
  (e.g. "Opus only") instead of always "7-day".
- When a refresh fails, the popover shows "Can't refresh — showing data from
  HH:MM" (hover for the error) instead of silently dimming.
- Keyboard shortcuts in the popover: ⌘D dashboard, ⌘R refresh, ⌘, settings,
  ⌘Q quit; exact reset times on hover over "resets in …".
- VoiceOver labels for the menu bar pill, usage bars, ring gauges and floating
  window rows.

### Added
- **Claude Fable 5 support.** The new model is recognized everywhere: correct
  "Fable 5" labels in the CLI breakdown (was showing the raw `claude-fable-5` id)
  and accurate cost accounting at its real rates ($10/$50 per MTok, including the
  `[1m]` long-context variant at standard pricing). Mythos 5 is covered too.
- **Future-proof limit windows.** Rate-limit windows are now decoded dynamically
  from the usage API instead of a fixed list — when Anthropic ships a new weekly
  window (e.g. a "Fable only" cap), it appears in the popover, history, burn-rate
  analytics and the large desktop widget without an app update.
- Future-proof model names: any new `claude-<family>-<version>` id labels itself
  correctly (e.g. a hypothetical `claude-zephyr-6-1` → "Zephyr 6.1").
- Time-bound banner: "Fable 5 included until Jun 22 — then uses extra credits"
  (auto-hides after June 22, 2026).

### Fixed
- **Opus CLI costs were 3× too high.** Opus 4.6–4.8 are billed at $5/$25 per MTok,
  but the app still used the old Opus 4/4.1 rates ($15/$75). The deprecated Opus
  4 / 4.1 keep their historical $15/$75 rates for old log entries.
- Dated model ids (e.g. `claude-haiku-4-5-20251001`) now match their exact pricing
  table entry instead of relying on the family fallback.

## [1.0.3] — 2026-05-30

### Fixed
- Weekly-limit windows with very low usage (≤ 1%) no longer jump to 100%. The usage
  API now reports percentages as 0–100 (a value of `1.0` means 1%); the app was still
  multiplying values ≤ 1.0 by 100, which pinned low-usage windows like "Sonnet only"
  at 100%. Percentages are now used as-is.

## [1.0.2] — 2026-05-29

### Fixed
- New Claude models now label themselves correctly — the display name is derived
  from the model ID (e.g. `claude-opus-4-8` → "Opus 4.8") instead of a hardcoded
  list, so a freshly-released model no longer shows up as a generic "Opus".
- Extra-usage credits bar was rendering at ~1% of its true fill (a 0–1 fraction
  wasn't scaled to a percentage); it now matches the "$X / $Y" figure beside it.
- CLI cost & token totals are now accurate: Claude Code logs each API response
  several times, so usage is de-duplicated by message id and summed over distinct
  responses (the old 10-second "max" grouping mixed and under-counted them).
- Usage percentages no longer blank out on a transient network/API error — the
  last known values stay visible (dimmed as stale) until the next good poll.
- Rate-limit (HTTP 429) handling now honours `Retry-After` and stops retrying
  within a poll cycle, so the app no longer contributes to its own rate limiting.
- "5h window observed peak" can no longer display a value above 100%.
- Activity heatmap no longer risks a crash on duplicate day entries.
- Project names containing spaces are recovered correctly (e.g. "Orion Gate
  mobile app" instead of "mobile / app").
- Fixed a brief "Updated -1s ago" flicker in the popover header.

## [1.0.1] — 2026-05-25

### Fixed
- App crash on launch caused by Swift 6 strict concurrency assertion in the
  `DispatchSourceTimer` background callback. The refresh loop now runs in a
  proper `Task.sleep` loop, fully isolated to the main actor.
- Sparkle automatic update checks disabled at launch (they were dialling an
  unconfigured appcast URL). The Settings → Updates → "Check for updates"
  button is still present; auto-checks will be re-enabled in 1.1 alongside the
  appcast and EdDSA key setup.

## [1.0.0] — 2026-05-25

### Added
- Menu bar widget showing Claude AI subscription usage
- Real-time percentages for current 5-hour session and weekly limits
- Per-model weekly limits: Opus, Sonnet, Claude Design, Cowork, OAuth apps
- Extra usage credits indicator (for plans that support it)
- Native macOS notifications at configurable thresholds (default 80% / 95%) with critical sound and time-sensitive interruption
- Quiet hours toggle (default 23:00–09:00)
- Daily summary notification (default 09:00 local) — "Yesterday: $X across N turns"
- Auto-refresh every 60 seconds (configurable: 30s / 1m / 5m)
- Liquid Glass styling on macOS 26+, graceful fallback to ultra-thin material on macOS 14+
- Dashboard window with sidebar:
  - **Overview** — burn rate prediction, today's CLI usage, usage windows
  - **Activity** — GitHub-style 52-week heatmap with 30d / 90d / 1y stat cards
  - **History** — daily cost chart with 5h / 24h / 7d / 30d / 90d range filter
  - **Insights** — week-over-week comparison, top project, biggest day, most-used model
- Desktop widgets via WidgetKit (Small / Medium / Large) with App Group sync
- Floating mini window — always-on-top compact view
- Burn rate prediction — "Hit limit in ~Xh Ym at current rate"
- Claude Code CLI stats from local JSONL parsing with smart turn grouping
- Optional Anthropic Admin API support for Team/Enterprise organisations
- Hover tooltip on menu bar icon with quick multi-line summary
- Launch at login via `SMAppService`
- Onboarding tour shown on first launch (skippable, replayable from Settings)
- Settings → Updates: Sparkle auto-update with "Check now" button
- Override of the `anthropic-beta` OAuth header for forward-compatibility
- Universal binary (arm64 + x86_64)
- Time-bound announcement banner for the May 13 — Jul 13, 2026 weekly +50% bonus (auto-hides after the end date)
