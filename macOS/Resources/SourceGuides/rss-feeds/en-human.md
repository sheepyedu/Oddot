# RSS & Atom Feeds

Public HTTPS blogs, newsletters and self-hosted RSSHub

Third-party connector. Verify the publisher and access scope to protect your privacy.

## Steps

![RSS & Atom Feeds](../../GuideImages/rss-feeds/en.svg)

1. Collect feed URLs · Gather public HTTPS RSS/Atom feed links (blogs, newsletters, tech digests or podcasts), or run your own self-hosted private RSSHub instance on localhost or your LAN (for example `http://127.0.0.1:1200`).

2. Add feeds or import OPML · Open RSS & Atom Feeds in Oddot, paste feed URLs or import an `.opml` list. If your private RSSHub requires an access key, enter it here (stored strictly in macOS Keychain).

3. Connect and sync · Click Connect and sync to pull recent titles, publish timestamps, links and article summaries via standard RSS 2.0 and Atom protocols.

4. Digest and search · Ask Oddot in Home chat to summarize daily updates, search past articles by topic or prepare personal briefings.

## Sync and privacy

- Strictly read-only feed aggregation supporting both public HTTPS feeds and your self-hosted local/LAN private RSSHub; Oddot never embeds third-party site cookies.
- Refreshes politely every 20 minutes while Oddot runs (respecting ETag and Last-Modified headers). When "Use in Oddot" is enabled, feed summaries may be sent to your selected model.
- Add or remove individual feeds, pause or disconnect anytime in details to clear local config and cache.
