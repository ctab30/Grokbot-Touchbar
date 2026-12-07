# Touch Hub

Your Grok Bot bots, living on your MacBook Pro's Touch Bar.

![Touch Hub on the Touch Bar](docs/touchbar.png)

Touch Hub takes over the Touch Bar in every app and gives each of your Grok Bot bots its own button, with its name and its avatar in the shape and color you picked.

- **Tap** a bot to jump straight to it in Grok Bot.
- **Hold** a bot to start a voice chat with it. The bar turns into a live waveform of the bot's voice, with Mute and Hang up buttons.

  ![Voice chat with Forge on the Touch Bar](docs/voice-mode.jpg)

- **Living avatars.** Bots blink and look around using Grok Bot's own animation frames.
- **Reply bounce.** When a bot answers, its avatar hops and your trackpad taps twice (you feel it with a finger on the trackpad).
- **At a glance.** Pinned bots come first, then the most recently active. Blue means unread messages, with a count. Orange means the bot is waiting on you.

It's an unofficial side project, not affiliated with Grok Bot or its makers.

## Requirements

- A MacBook Pro with a Touch Bar
- macOS 14.4 or later (for the Core Audio process tap behind the waveform)
- Grok Bot installed in `/Applications`
- Xcode or the Command Line Tools (`swiftc`)

## Install

```sh
git clone https://github.com/ctab30/touch-hub.git
cd touch-hub
./build.sh
```

`build.sh` compiles the app, installs it to `~/Applications/Touch Hub.app`, and registers a LaunchAgent so it starts at login and restarts if it quits.

The first time you hold a bot, macOS asks for two permissions:

1. **Accessibility**, so Touch Hub can press Grok Bot's "Start voice chat", "Mute" and "Hang up" buttons for you.
2. **Audio capture**, so it can read Grok Bot's audio for the waveform. It only listens to Grok Bot, never your mic or other apps.

If you have an Apple Development certificate, the build signs with it so macOS keeps the Accessibility permission across rebuilds. Set `SIGN_ID` to choose a different identity.

## How it works

- **The always-on bar** uses the private `DFRFoundation` / `NSTouchBar` system-modal API, the same trick tools like MTMR use, at full width.
- **Bot data** comes from Grok Bot's local cache in `~/Library/Application Support/Grok Bot/sand-client-persistence`. Touch Hub polls it every few seconds and sends nothing over the network.
- **Opening a bot** uses Grok Bot's own `grokbot://app/v1/agent?id=…` link.
- **Avatars** are Grok Bot's face sprite strips, tinted with its palette. They aren't in this repo; `scripts/extract-avatars.py` copies them out of your installed copy of Grok Bot when you build. Shapes without a sprite fall back to the blob.
- **The waveform** comes from a Core Audio process tap on Grok Bot's processes, drawn at 30 fps.

## Uninstall

```sh
launchctl bootout gui/$(id -u) ~/Library/LaunchAgents/com.connortabora.touchhub.plist
rm ~/Library/LaunchAgents/com.connortabora.touchhub.plist
rm -rf ~/Applications/"Touch Hub.app"
```

## License

MIT
