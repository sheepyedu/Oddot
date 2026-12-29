# Personal Ledger

Self-hosted ezBookkeeping or local MCP ledger summary

Third-party connector. Verify the publisher and access scope to protect your privacy.

## Steps

![Personal Ledger](../../GuideImages/ezbookkeeping/en.svg)

1. Start local ledger service · Run your self-hosted `ezBookkeeping` instance (or a compatible local ledger MCP server) on your Mac or LAN host and enable its local MCP endpoint.

2. Generate an API token · Create a dedicated token in your local `ezBookkeeping` security settings (prefer read-only scopes if you only need spending reviews).

3. Bind in Oddot · Open Personal Ledger in Oddot and enter your localhost or LAN MCP URL and token. Credentials are stored strictly in macOS Keychain.

4. Connect and review · Click Connect and sync to test connectivity, then review monthly cash flow, category budgets and balance summaries in Home chat. Any ledger write action requires your explicit confirmation first.

## Privacy and safety

- Your ledger remains under your own self-hosted local/LAN server; Oddot never requests bank logins or uploads transactions to third-party finance clouds.
- To protect financial privacy, ledger entries are excluded from automatic Dreaming by default and are only searchable if you turn on "Use in Oddot".
- Pause or disconnect anytime in details to remove local credentials and cache, and revoke the token inside `ezBookkeeping`.
