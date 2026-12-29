# Aqara Home

Smart home device status, scene control and energy usage

Third-party connector. Verify the publisher and access scope to protect your privacy.

## Steps

![Aqara Home](../../GuideImages/aqara-home/en.svg)

1. Aqara authorization · Sign in with your Aqara account at https://agent.aqara.com/login, grant access and copy your API key or token.

2. Oddot · Open Aqara Home in Oddot and paste the credential. Oddot connects directly to Aqara's official remote MCP (https://ai-echo.aqara.cn/echo/mcp by default, or enter `agent.aqara.com` in scope to use https://agent.aqara.com/open/mcp) and stores tokens only in macOS Keychain.

3. Verify connection · Confirm the third-party notice and click Connect and sync to verify cloud connectivity and available home device tools.

4. Status checks and confirmed control · Reading device status, sensor values and energy usage runs automatically in Home chat. Before toggling devices, adjusting climate settings, triggering scenes or editing automations, Oddot always requires your explicit confirmation.

## Device safety and privacy

- Physical control gate: Device status and energy checks are read-only. Every hardware action, scene run or automation change is gated behind mandatory confirmation; avoid exposing smart locks or security disarm actions to routine scenes.
- Oddot never stores your Aqara password and never operates devices silently in the background; credentials stay only in macOS Keychain.
- Pause or disconnect anytime in details to clear local tokens, and revoke old tokens on Aqara's authorization page.
