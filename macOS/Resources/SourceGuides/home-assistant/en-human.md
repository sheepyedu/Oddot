# Home Assistant

Local smart home hub via Home Assistant and ha-mcp

Third-party connector. Verify the publisher and access scope to protect your privacy.

## Steps

![Home Assistant](../../GuideImages/home-assistant/en.svg)

1. Run local Home Assistant · Install and operate Home Assistant on your own Mac, NAS or LAN host, and integrate your Mijia, Tuya, Midea, Haier, Matter or Zigbee2MQTT devices locally inside HA.

2. Configure `ha-mcp` and token · Create a Long-Lived Access Token in your Home Assistant profile. When connecting through local `ha-mcp`, strongly enable `redact_secrets=true` so tokens, coordinates and sensitive attributes are redacted automatically.

3. Bind in Oddot · Open Home Assistant in Oddot and enter your localhost or LAN endpoint and access token. Credentials are stored strictly in macOS Keychain.

4. Query and confirm actions · Click Connect and sync to verify exposed entities, then check sensor readings or run scenes in Home chat.

## Safety and privacy

- Communicates only with your self-hosted local/LAN Home Assistant instance; Oddot never asks for your Mijia, Tuya, Midea or Haier cloud passwords.
- Enable `redact_secrets=true` in `ha-mcp` and expose only needed entities. Device controls require confirmation, and high-risk security actions (door locks, alarm disarming, security modes or garage doors) enforce strict confirmation before execution.
- Pause or disconnect anytime in details to clear local tokens, and revoke the Long-Lived Access Token in your Home Assistant profile.
