# Futu Cloud

Live market quotes, watchlists and read-only holdings

Third-party connector. Verify the publisher and access scope to protect your privacy.

## Steps

![Futu Cloud](../../GuideImages/futu-cloud/en.svg)

1. Futu Cloud authorization · Sign in through Futu's official cloud MCP endpoint (https://mcp.futunn.com/mcp) to obtain your access token. Start with read-only permissions only (such as `quote:read` and `trade:read`), and leave trading write scopes (`trade:write`) unchecked.

2. Oddot · Open Futu Cloud in Oddot and paste your authorization token. Oddot connects directly to Futu's official cloud MCP (https://mcp.futunn.com/mcp) and stores credentials only in macOS Keychain.

3. Verify connection · Confirm the third-party notice and click Connect and sync to verify connectivity and inspect the exact tool scope granted to your token.

4. Quotes, watchlists and holdings · Query live quotes, watchlists and portfolio holdings in Home chat. If your token includes any write capability, Oddot enforces an explicit confirmation prompt before any change runs.

## Permissions and privacy

- Start with read-only scopes: Grant only quote and portfolio read permissions first and avoid trading write permissions to prevent accidental orders at the token level. Market data is informational only and is not investment advice.
- Oddot never stores your Futu login password or trading PIN; authorization tokens remain solely in macOS Keychain.
- Pause or disconnect anytime in details to clear local credentials, and revoke authorized apps in your Futu account security settings.
