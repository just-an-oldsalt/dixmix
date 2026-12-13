# Grok cloud vs Apple Music (honest limits)

dixmix is built for **Grok Bot + a Mac**. This note is for “could the **cloud** agent do it alone?”

## How Grok Bot is split today

Public reverse-engineering and Grok’s own docs describe two runtimes:

| Piece | Where it runs | What it can touch |
|-------|----------------|-------------------|
| **Agent / “box”** | xAI-managed **Linux** VM in the cloud | Shell, files, MCP, browser inside that VM |
| **Local exec** | **Your Mac** (daemon when the app is open) | Real `~/`, Terminal, files—when you allow **local commands** |

Playlist work needs **your Music library**, **Music.app**, and **StoreKit** user authorization. Those exist on the Mac, not in the Linux box.

So today the supported pattern is: **cloud Grok thinks, Mac hands execute** — e.g. `dixmix search … --json` via local exec.

## What does *not* work on Grok cloud alone

Running the **shipped `dixmix` binary inside the Linux box**:

- **OS** — macOS-only (Swift, `iTunesLibrary`, Apple Events to Music).
- **Library read** — play counts and local tracks come from **Music.app’s library on disk**, not from a generic REST “give me my library” call.
- **User token** — dixmix mints a **Music User Token** via `SKCloudServiceController` on the Mac; that ties writes to the logged-in subscriber on that machine.
- **Playlist delete/replace** — same-named playlist cleanup uses **Automation → Music** when the REST API cannot delete library playlists.

You cannot apt-install your way out of this on Linux.

## Paths that *could* extend reach (stretch → realistic)

### 1. Keep hybrid local exec (recommended, what we ship)

No dixmix change required. User: Mac online, Grok app open (or daemon), local commands on. Cloud agent calls `dixmix` on the Mac.

**Gap:** Mac asleep / away → no execution until it wakes.

### 2. Self-hosted Grok worker **on a Mac**

Grok Build’s **self-hosted machines** run **tools on hardware you register** (docs mention Mac for iOS work). Agent loop stays in the cloud; **shell runs on your Mac**.

That is architecturally the same as local exec, but can stay up on a dedicated Mac mini with the repo, `dixmix` on `PATH`, and Music logged in—not a Linux cloud VM running dixmix.

### 3. Mac-side relay (old MCP / HTTP direction)

A small always-on listener on the Mac (LaunchAgent) exposing `library` / `search` / `playlist` over HTTPS or MCP; cloud agent calls it through a tunnel. **Still requires a Mac**; adds ops and security review. dixmix intentionally dropped the in-repo MCP server in favor of CLI + local exec.

### 4. Linux-only “music API client” (new product, not dixmix)

Reimplement against **Apple Music API** from Linux with:

- Embedded **developer token** (same as release DMG).
- Some supported way to get a **music user token** for the subscriber (today that’s Apple-platform StoreKit / Music app flows, not a documented headless Linux path).
- **No local library** unless the user exports data from Mac periodically (Music → library XML, or `dixmix library --summary --json` cron’d to a file in iCloud/Drive the cloud can read).

That would be a different tool; it would **not** replace local taste/play-count signals without a sync step.

### 5. Read-only continuity off Mac

Mac cron: `dixmix library --summary --json` → file or Binnacle page. Cloud Grok reads that artifact for context but still needs the Mac (or relay) for **writes**.

## Bottom line

| Goal | Grok cloud only (Linux box) | Mac in the loop |
|------|-----------------------------|-----------------|
| Search catalogue | Maybe*, with tokens | **Yes** (`dixmix search`) |
| Read play counts / library | **No** | **Yes** (`dixmix library`) |
| Create / replace playlists | **No** (practically) | **Yes** (`dixmix playlist …`) |

\*Catalogue-only on Linux still needs Apple’s user + developer token story; dixmix does not target that runtime.

**Verdict:** Supporting **Grok cloud without any Mac** is a **stretch** for *full* dixmix behavior. Supporting **Grok cloud chat with a Mac execution surface** (local exec or self-hosted Mac worker) is **already the design** and matches what Apple allows for library + Music.app integration.