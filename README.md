# dixmix

**Let Grok work with your Apple Music on this Mac.**

You need **Grok on a Mac** (Grok Bot with commands on *this computer*, not chat-only in the cloud). dixmix runs on that same machine where the **Music** app and your library live.

Turn on **local command execution** in Grok. Then you can ask for playlists in plain language — Grok runs dixmix for you. macOS may ask to allow library access and control of Music the first time; stay signed into Apple Music in the **Music** app.

No developer setup. No API keys. No server.

---

## Install

**You can do this yourself, or ask Grok** (with local commands enabled) to download the release, copy `dixmix` into `~/bin`, and confirm `dixmix --version`.

1. Download **[dixmix for Mac (Apple silicon)](https://github.com/just-an-oldsalt/dixmix/releases/latest)** — the `.dmg` file.
2. Open it and copy **`dixmix`** into **`~/bin`** (or anywhere on your PATH).
3. Optional check in Terminal: `dixmix --version`

---

## Using Grok

1. **Local commands on** — Grok must be allowed to run shell commands on your Mac (install, search, playlist changes).
2. Examples you can type in chat:
   - “Make a playlist called *Road trip* with upbeat country I haven’t played much.”
   - “What do I listen to most? Put ten similar songs in a new playlist.”
   - “Refresh my *Sunday* playlist with quieter acoustic tracks.”

You do not need to learn Terminal commands.

---

## License

MIT — see [LICENSE](LICENSE).

---

<details>
<summary>Developers &amp; other AI tools</summary>

See [AGENTS.md](AGENTS.md) for the `--json` command reference. See [CONTRIBUTING.md](CONTRIBUTING.md) to build from source. [Grok cloud vs Mac](docs/grok-cloud-and-apple-music.md) explains why a Mac (or local exec) is required.
</details>