# Remote Codex · Agent

- id · `codex-remote`
- cwd · `~`
- Source reference (optional) · `oddot_connectors/codex_remote/ONBOARDING.md`
- Data · Incrementally fetch plain-text remote Codex conversations over SSH and store pointer-only file references.

## What to do

1. In Oddot, open Connectors → Remote Codex and click Manage servers. Add or edit the SSH host, check its identity and allow SSH connections.

2. In Oddot, set CODEX_HOME to the remote data folder and save. Use `~/.codex` or an absolute path such as `/data/dev/codex-profile`. Enter `$CODEX_HOME` only if non-interactive SSH provides it.

3. In Oddot, return to Remote Codex, check Sync folder and click Probe. If the resolved path differs, it appears under Last verified. Click Sync and check the last successful sync time.

4. In Oddot, return to Home and search remote discussions by project, date or topic. Fetch referenced remote files only when you explicitly request them.

## CLI notes

Each remote server requires verified noninteractive SSH access plus Python 3 and SQLite. Read-only history sync does not require a remote daemon or copying remote credentials.

## Permissions

Requires user-approved SSH host access and read permission on the chosen remote Codex data directory. When the local privacy filter is active, batches are filtered before commit and never bypass protection.

## Procedure

Use the installed Oddot app directly. Replace uppercase placeholders with confirmed server IDs and paths.

```sh
"$HOME/Applications/Oddot.app/Contents/MacOS/Oddot" --connector --cli codex-remote probe --server-id SERVER_ID
"$HOME/Applications/Oddot.app/Contents/MacOS/Oddot" --connector --cli codex-remote sync-all
```

## Verification

```sh
"$HOME/Applications/Oddot.app/Contents/MacOS/Oddot" --connector --cli codex-remote status --server-id SERVER_ID
```

Check the resolved remote path, latest sync timestamp, and synced thread/message counts. Offline hosts keep prior local cache intact.

## Recovery and handoff

1. Stop immediately on host fingerprint change or unreadable directory while preserving existing cache.

2. Keep syncing paused when the local privacy filter is offline or times out; never write unfiltered text.

3. Never log secrets, private paths, or raw conversation text.
