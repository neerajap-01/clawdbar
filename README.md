# clawdbar

A little Claude on your MacBook Touch Bar that shows what Claude Code is doing, puts every slash command one tap away, shows your plan usage, lets you jump between conversations, stops Claude with one tap, and, when you're idle, wanders the whole bar and plays with a friend.

Works with Claude Code in **Terminal** and in the **Claude desktop app**.

<img width="617" alt="clawdbar on a 13-inch Touch Bar while Claude works: the mascot hammering, 'Running a command (1m 6s · ↓ 2.7k)', a red stop button, and the four page buttons" src="docs/images/clawdbar-working.png" />

> **Credits.** clawdbar is built on [Touchbar Claude](https://github.com/nokzon/touchbar-claude) by [Janelle Tan](https://github.com/nokzon) (the mascot, its animations and session tracking) and [Touchbar Claude+](https://github.com/SyedAliAsghar-512/touchbar-claude) by [@SyedAliAsghar-512](https://github.com/SyedAliAsghar-512) (the command bar, the Stats page and usage in the Claude app). Both are MIT licensed; see [License](#license).

<br>

## What it does

Four buttons on the right of the bar switch pages:

| Button | Page | What it does |
|:---:|---|---|
| mascot | **Status** | The animated mascot: Ready, Building, Needs you, Done. While Claude works: what it's doing, time, tokens and running subagents, plus a stop button |
| **/** | **Commands** | Every slash command in a scrollable row. Tap one to type it into Claude |
| gauge | **Stats** | 5-hour and weekly plan usage, context used, today's tokens, prompts and sessions. Hold CONTEXT to compact |
| chat bubbles | **Conversations** | Your Claude Code conversations. Tap one to open it |

### Status page

While Claude works, the subtitle reads like Claude Code's own spinner:

```
Puzzling...   Reading files   (1m 23s · ↓ 4.2k)   👥 2
```

- **What it's doing:** reading files, running a command, editing, searching, and so on.
- **(time · ↓ tokens):** how long this turn has run and how many tokens Claude has written so far. The token count updates as each reply finishes rather than counting up live, and covers the main agent only.
- **👥 2:** subagents running right now. Hidden when there are none.
- **The words** ("Puzzling", "Wrangling"...) come from Claude Code's own list. Claude Code doesn't share which word it's showing, so the bar picks its own.

**Stop:** while Claude works, a red **■** sits at the right of the page. Tap it and the bar asks **"Stop Claude in <project>? Yes / No"** (it cancels itself after 6 s). **Yes** brings that session's app to the front and presses Esc. The bar notices the interrupt from the session's transcript and goes back to **Ready**, also when you press Esc on the keyboard yourself.

When Claude needs you, the bar jumps back to the Status page, whichever page you were on.

#### Ready · Building · Needs you · Done

<img width="1085" height="30" alt="Ready" src="https://github.com/user-attachments/assets/058f16f5-76c1-4f45-9292-b77e7c42cda8" />
<img width="1085" height="30" alt="Building" src="https://github.com/user-attachments/assets/f3cc5c26-6fd3-4e77-859f-e0691de239e5" />
<img width="1085" height="30" alt="Needs you" src="https://github.com/user-attachments/assets/0b59dc49-53f1-4e6f-96f6-c5e7075de15d" />
<img width="1085" height="30" alt="Done" src="https://github.com/user-attachments/assets/a2861c89-4eed-4410-bb4d-6cda91e292b5" />

#### Free roam (idle for a minute)

After 60 seconds of Ready on the Status page, the text goes away and the mascot gets the whole bar. It walks to random spots and looks around, hops, waves, types on a little laptop, bounces a ball, or naps with floating z's. After 3 minutes a friend walks in to say hello and play catch, then waves and leaves; it comes back about every 5 minutes. Anything happening in Claude brings the normal page straight back.

<img width="471" alt="Roaming: the mascot at a little laptop" src="docs/images/clawdbar-roam-laptop.png" />
<img width="471" alt="Roaming: the mascot playing catch with a visiting friend" src="docs/images/clawdbar-roam-friend.png" />

Preview it without waiting: menu bar icon → **Preview animation → Roaming** or **Friend visit**.

### / Commands

<img width="540" alt="The commands page: /compact, /clear, /context, /usage, /model, /rewind, /resume" src="docs/images/page-commands.png" />

- **All your commands:** Claude Code's built-ins, your own from `~/.claude/commands` and `~/.claude/skills`, the project's `.claude/commands` and `.claude/skills`, and the skills of every plugin you have turned on.
- **Colour-coded:** white for built-ins, gold for the project's, coral for yours, blue for plugins.
- **Tap to type:** brings the app running Claude to the front (Terminal, iTerm, VS Code or the Claude app) and types the command. You press Return, or turn on menu bar icon → **Run slash commands right away**.
- In the Claude app, terminal-only commands (`/config`, `/hooks`, `/permissions`...) are left out.
- Sliding your finger scrolls; only a tap runs anything.

### Stats

<img width="540" alt="The stats page: 5 hours 3%, week 23%, context 234k/1M, 11.6M tokens today, 4 prompts" src="docs/images/page-stats.png" />

- **5 HOURS / WEEK:** how much of your plan you've used and when each limit resets (↻). Shows **AS OF** once it's more than 5 minutes old.
- **CONTEXT:** how full the context window is for the Claude session in the app you're using (otherwise the session the mascot is showing).
- **Hold CONTEXT** for half a second: **"Compact <project> · 234k? Yes / No"**. Yes types `/compact` into that session.
- **TOKENS TODAY · PROMPTS · SESSIONS:** totals since midnight across every session.

Plan usage comes from the last Terminal session that reported it. If it says *send a prompt in Terminal*, run `claude` in Terminal once and send any message. Usage limits only exist for Claude subscriptions, not API keys.

### Conversations

The list follows the app you're in:

| You're in | The list shows | Tapping one |
|---|---|---|
| **Terminal** | Claude Code conversations started in a terminal, every project, newest first | Opens a **new Terminal tab** in that folder and runs `claude --resume <id>` |
| **Claude desktop app** | The app's Claude Code sessions (archived ones hidden) | Opens it **in the app** |
| anything else | The list for the app the mascot's session runs in | |

Each item shows its title, project and age, e.g. *Fix login bug · my-app · 2h*. Only titles are read (or your first message, for a conversation without a title); nothing leaves your Mac. Chats from the Claude app aren't listed: they're only stored in your claude.ai account, not on the Mac.

### Tap and hold the mascot

- **Tap** to jump back to your Claude session.
- **Hold** to see model and effort, context used and its limit, 5-hour and weekly usage, project and branch.

### Comes and goes with Claude

clawdbar shows up when you open the Claude desktop app or start `claude` in a terminal, and leaves a few seconds after they've all closed. While away it sleeps in the background. Want it there all the time? Menu bar icon → turn off **Only while Claude is running**.

### Keep the Touch Bar lit

macOS dims and then switches off the Touch Bar when you haven't used the keyboard or trackpad for a while. With menu bar icon → **Keep Touch Bar lit while Claude is open** (on by default), clawdbar tells macOS every 30 seconds that the Mac is in use while Claude is open, so its idle timer doesn't run out.

> **Heads up:** that also stops the screen from sleeping and the Mac from **auto-locking** while Claude is open. Turn the option off if you step away from your Mac with Claude open.

<br>

## Install („• ֊ •„)

You need a MacBook Pro with a Touch Bar and Xcode or the Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/neerajap-01/clawdbar.git
cd clawdbar
./install.sh --login
```

This builds the app (it's called **Touchbar Claude** in macOS), adds the Claude Code hooks to `~/.claude/settings.json` (a backup is saved next to it as `settings.json.claudebar-backup`), starts it, and has it start every time you log in. Use `./install.sh` without `--login` if you'd rather start it yourself.

Claude Code sessions that were already open pick up the hooks when you restart them.

### Allow it to type (one time)

Typing commands, stop, compact and opening Terminal conversations all press keys for you, which needs macOS's Accessibility permission. The first time you use one, macOS asks to let **Touchbar Claude** control your computer: click **Open System Settings**, turn **Touchbar Claude** on, then **restart the app** (menu bar icon → Quit, then open Claude again or run `open "build/Touchbar Claude.app"`). macOS only applies the permission to an app after it restarts.

It only ever types what you tapped, and only once the app running Claude is in front.

### Keep the permission across rebuilds (optional)

An unsigned build gets a new identity every time it's built, so macOS asks again after each rebuild. `build.sh` signs with an **Apple Development** certificate if you have one (any Xcode sign-in gives you one). Without one, make a local signing certificate once, and `build.sh` will use it automatically:

```bash
mkdir -p /tmp/clawdbar-cert && cd /tmp/clawdbar-cert
cat > cfg.cnf <<'EOF'
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = Touchbar Claude Local Signing
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF
openssl req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem -days 3650 -config cfg.cnf
P=$(openssl rand -hex 16)
openssl pkcs12 -export -inkey key.pem -in cert.pem -out id.p12 -passout pass:$P \
  -name "Touchbar Claude Local Signing" -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1
security import id.p12 -k ~/Library/Keychains/login.keychain-db -P $P -T /usr/bin/codesign
security add-trusted-cert -r trustRoot -p codeSign -k ~/Library/Keychains/login.keychain-db cert.pem   # asks for your password
rm -f key.pem id.p12
```

Then rebuild (`./install.sh --login`) and grant Accessibility once more, the way described in [If typing doesn't work](#if-typing-doesnt-work). From then on rebuilds keep the permission.

### Already have a status line?

The installer leaves your status line in place, so the context limit and usage won't show. To get both, add this near the top of your status line script:

```bash
input=$(cat)
[ -x "$HOME/.claude/claudebar/claudebar-statusline.sh" ] && printf '%s' "$input" | "$HOME/.claude/claudebar/claudebar-statusline.sh"
```

If your script already has a line like `input=$(cat)`, add only the second line below it, using your own variable name. Thanks to [@TheIrrelevant](https://github.com/TheIrrelevant) for the tip!

<br>

## Troubleshooting

### If typing doesn't work

It says *"Allow Touchbar Claude in Accessibility"* even though it's switched on: macOS stored the permission for an older build. Clear it and let the app ask again:

```bash
tccutil reset Accessibility com.touchbarclaude.app
tccutil reset PostEvent com.touchbarclaude.app
launchctl kickstart -k gui/$(id -u)/com.touchbarclaude.app 2>/dev/null || { pkill -x TouchbarClaude; open "build/Touchbar Claude.app"; }
```

Then use a command or stop once: macOS asks; turn **Touchbar Claude** on (don't add it with **+**, which can record a stale build), and restart the app with the last line above.

### Other

- **The bar shows "working" after you stopped Claude:** fixed: interrupts are read from the transcript. If you see it, restart the app.
- **No agent count:** the `SubagentStart` / `SubagentStop` hooks are missing from `~/.claude/settings.json`. Run `./install.sh` again and restart your Claude sessions.
- **No plan usage:** send one prompt in Terminal (`claude`). The Claude app doesn't run status lines.
- **Buttons missing on the right:** the page is too wide for your Touch Bar. Set a smaller width, e.g. `defaults write com.touchbarclaude.app pageWidth -float 440`, and restart the app.
- **Whole Touch Bar goes dark:** that's macOS saving power; see [Keep the Touch Bar lit](#keep-the-touch-bar-lit).

<br>

## Setting up with an AI coding agent

These steps are written so Claude Code (or any coding agent) can set clawdbar up for you and check each step. Agent: run them in order, check each result before moving on, and ask the user whenever a step says so.

1. **Check the Mac.** `sysctl -n hw.model` should be a MacBook Pro with a Touch Bar (2016–2022, e.g. `MacBookPro16,1`, `Mac14,7`). `xcode-select -p` must print a path; if not, ask the user to run `xcode-select --install`.
2. **Get the code.** `git clone https://github.com/neerajap-01/clawdbar.git && cd clawdbar`.
3. **Check for an existing status line.** `python3 -c "import json,os;print(json.load(open(os.path.expanduser('~/.claude/settings.json'))).get('statusLine'))"`. If it prints anything other than `None`, the user has their own status line: after installing, add the two lines from [Already have a status line?](#already-have-a-status-line) to that script (show the user the change first).
4. **Optional, ask the user first:** create the signing certificate from [Keep the permission across rebuilds](#keep-the-permission-across-rebuilds-optional). It adds a certificate to their login keychain and asks for their password.
5. **Install.** `./install.sh --login`. Check: `grep -c claudebar-hook ~/.claude/settings.json` prints 9 (one per hook), and `pgrep -lx TouchbarClaude` shows the app running.
6. **Ask the user to restart** any open Claude Code sessions so they pick up the hooks.
7. **Accessibility.** Ask the user to use a slash command from the **/** page once, accept macOS's prompt and turn **Touchbar Claude** on. Then restart the app: `launchctl kickstart -k gui/$(id -u)/com.touchbarclaude.app`. If it still says *Allow…*, follow [If typing doesn't work](#if-typing-doesnt-work).
8. **Verify on the Touch Bar.** `screencapture -b /tmp/touchbar.png` saves an image of the Touch Bar; look at it to confirm the mascot and the four buttons show. While a Claude session is working, `ls ~/.claude/claudebar/sessions` lists it, and the capture shows the subtitle and the red ■.
9. **Tell the user** about the **Keep Touch Bar lit** option (on by default) and that it stops auto-lock while Claude is open.

All of clawdbar's files are in `~/.claude/claudebar` (sessions, status, agents) and `~/Library/LaunchAgents/com.touchbarclaude.app.plist`. Nothing is sent over the network.

<br>

## Everyday use (๑'ᵕ'๑)⸝*

- **Start it:** just open Claude. With `--login` it's already waiting. Without it: `open "build/Touchbar Claude.app"`
- **Switch pages:** the four buttons on the right of the bar
- **Run commands without pressing Return:** menu bar icon → Run slash commands right away
- **Keep it on the Touch Bar even without Claude:** menu bar icon → turn off Only while Claude is running
- **Preview an animation:** menu bar icon → Preview animation (Idle, Building, Needs you, Done, Roaming, Friend visit)
- **Quit it:** menu bar icon → Quit Touchbar Claude
- **After changing the code:** `./install.sh --login` rebuilds and restarts it

## Updating 〜⁠(⁠꒪⁠꒳⁠꒪⁠)⁠〜

```bash
cd clawdbar && git pull && ./install.sh --login
```

## Uninstall (•́ ᴖ •̀)

```bash
./install.sh --uninstall
```

This removes the hooks, the status line, the login item and the app's files in `~/.claude/claudebar`. You can also remove Touchbar Claude in Privacy & Security → Accessibility, and delete the "Touchbar Claude Local Signing" certificate in Keychain Access if you made one.

<br>

## How it works

- `hooks/claudebar-hook.sh` runs on Claude Code's hooks and writes each session's state to `~/.claude/claudebar/sessions`, running subagents to `~/.claude/claudebar/agents`, and the app hosting each session plus the project's own slash commands to `~/.claude/claudebar/meta`.
- `hooks/claudebar-statusline.sh` saves what Claude Code gives status lines (plan usage, context window) to `~/.claude/claudebar/status`. It prints nothing.
- The app (`Sources/`) reads those files plus the session transcripts in `~/.claude/projects` (tokens, interrupts, conversation titles) and the Claude app's session list. It makes no network requests.

| File | What's in it |
|---|---|
| `Sources/main.swift` | Touch Bar setup, pages, session tracking, stop and compact, keep-lit, menu bar |
| `Sources/Mascot.swift` | The mascot and its animations |
| `Sources/Roam.swift` | Free roam: activities, laptop, ball, nap and the friend's visit |
| `Sources/Conversations.swift` | The Conversations page and reading the conversation lists |
| `Sources/ConfirmStrip.swift` | The Yes / No strip used by stop and compact |
| `Sources/Details.swift` | Long-press details, usage limits, tokens and interrupts from transcripts |
| `Sources/Commands.swift` | Slash command list and typing into Claude |
| `Sources/Stats.swift` | Plan usage, today's totals and the Stats page |
| `Sources/Presence.swift` | Notices when the Claude app or Claude Code starts and quits |

<br>

## License

Original [Touchbar Claude](https://github.com/nokzon/touchbar-claude) made by [Janelle Tan](https://github.com/nokzon). Command bar, Stats page and Claude app usage added by [@SyedAliAsghar-512](https://github.com/SyedAliAsghar-512) in [Touchbar Claude+](https://github.com/SyedAliAsghar-512/touchbar-claude). Conversations, stop, compact, subagent and token display, free roam and keep-lit added in clawdbar by [@neerajap-01](https://github.com/neerajap-01). Released under the [MIT License](LICENSE).

If you share or build on this, please keep the copyright notice and link back to all three.
