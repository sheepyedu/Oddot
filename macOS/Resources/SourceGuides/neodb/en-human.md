# NeoDB

Personal books, movies, music, games and podcasts via REST API

Third-party connector. Verify the publisher and access scope to protect your privacy.

## Steps

![NeoDB](../../GuideImages/neodb/en.svg)

1. Create an access token · Sign in to your NeoDB instance (such as official `neodb.social` or your self-hosted instance) and generate a personal Access Token in account developer settings.

2. Bind in Oddot · Open NeoDB in Oddot and enter your instance domain and Access Token. Oddot connects directly to your chosen NeoDB REST API and stores the token only in macOS Keychain.

3. Connect and sync · Click Connect and sync to pull your wishlist, in-progress, completed and dropped shelves, ratings, tags and short reviews across books, movies, music, games and podcasts.

4. Review and search · Check the synced count and timestamp; when "Use in Oddot" is enabled, you can search and revisit your media log in Home chat.

## Sync and privacy

- Read-only sync of your personal shelves and short reviews; Oddot never stores your NeoDB password and never edits or publishes posts on your behalf.
- Refreshes every 20 minutes while Oddot runs. When "Use in Oddot" is enabled, synced records may be sent to your selected model for search, Dreaming and reviews.
- Pause or disconnect anytime in details to clear local tokens and snapshots, and revoke the Access Token in your NeoDB account settings.
