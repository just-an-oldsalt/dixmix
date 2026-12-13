# dixmix

**Let Grok (or another assistant) work with your Apple Music on this Mac.**

dixmix is a small program that runs on your computer. When Grok Bot has permission to run commands here, it can look at what you listen to, find songs on Apple Music, and create or update playlists for you. You describe what you want in chat; the assistant does the rest.

No extra accounts beyond **Apple Music** on this Mac. No menu-bar app. No server to run.

**Building from source or wiring another agent?** See [CONTRIBUTING.md](CONTRIBUTING.md) and [AGENTS.md](AGENTS.md).

---

## Install

1. Open **[Releases](https://github.com/just-an-oldsalt/dixmix/releases/latest)** and download the macOS `.dmg` for your Mac (Apple silicon: `arm64`).
2. Open the disk image and copy **`dixmix`** into a folder that’s on your PATH, for example **`~/bin`**.
3. In Terminal, check it runs:

   ```bash
   dixmix --version
   ```

That’s it for normal use. The release build is signed and notarized; you do **not** need an Apple Developer account or MusicKit keys.

---

## First time on this Mac

macOS may ask you to allow:

- **Apple Music / Media** — so dixmix can read your library  
- **Music (Automation)** — so it can create or update playlists in the Music app  

Say yes. Stay **signed in to Apple Music** in the Music app if you want new playlists or songs added to your library.

---

## Using it with Grok Bot

1. Turn on **execution on this computer** (or whatever lets Grok run trusted commands on your Mac).
2. Make sure **`dixmix`** is installed and on the PATH Grok uses (often the same as your Terminal).
3. Ask in plain language, for example:
   - “Make a playlist called *Road trip* with upbeat country I haven’t heard.”
   - “What do I play most? Suggest ten songs like that and put them in a new playlist.”
   - “Rename / replace my *Sunday* playlist with slower acoustic stuff.”

Grok will run dixmix behind the scenes. You don’t need to type commands yourself unless you want to.

---

## Try it yourself (optional)

If you like Terminal, these are the same tools Grok uses:

```bash
dixmix library --summary --json
dixmix search "song or artist" --json
dixmix playlist list --json
```

Add **`--json`** when something else (a script or agent) needs machine-readable output.

---

## License

MIT — see [LICENSE](LICENSE).