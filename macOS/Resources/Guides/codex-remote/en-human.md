# Remote Codex

Incrementally sync plain-text Codex conversations from remote SSH servers while keeping attachments and large files as remote references for offline search and reviews.

## What to do

1. In Oddot, open Connectors → Remote Codex and click Manage servers. Add or edit the SSH host, check its identity and allow SSH connections.

2. In Oddot, set CODEX_HOME to the remote data folder and save. Use `~/.codex` or an absolute path such as `/data/dev/codex-profile`. Enter `$CODEX_HOME` only if non-interactive SSH provides it.

3. In Oddot, return to Remote Codex, check Sync folder and click Probe. If the resolved path differs, it appears under Last verified. Click Sync and check the last successful sync time.

4. In Oddot, return to Home and search remote discussions by project, date or topic. Fetch referenced remote files only when you explicitly request them.

## Permissions

1. On the remote server, ensure your SSH account supports noninteractive sign-in, can read the selected Codex directory, and has Python 3 and SQLite installed.

2. In Oddot, remote history sync never uploads Mac credentials, keys or local memory. To run tasks on the server, switch the host separately in Work.

## Access and limits

Syncs visible user and assistant text incrementally and stores remote file references without downloading large files, images or credentials automatically. Local cache remains readable when the server is offline.

## Verification

In Oddot, click Done to return to the list and reopen the source. Its Last successful sync should now show the time of your test.

In Oddot, previous synced records stay intact if the server goes offline or the path changes. Verify network, SSH alias and remote path, then click Sync now.

In Oddot, scheduled sync defaults to every 20 minutes. Click the interval on the card to change it, or choose On demand to refresh manually. Existing settings are kept.
