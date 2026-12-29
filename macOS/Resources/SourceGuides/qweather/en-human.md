# QWeather

Dedicated host live weather, alerts and lifestyle indices

Third-party connector. Verify the publisher and access scope to protect your privacy.

## Steps

![QWeather](../../GuideImages/qweather/en.svg)

1. QWeather Console · Sign in at https://console.qweather.com, copy your dedicated API Host from Settings (must end with `.qweatherapi.com`; do not use deprecated shared public hosts), and create an Ed25519 JWT credential (upload your Ed25519 public key and record the Credential ID and Project ID) or a project API key.

2. Oddot · Open QWeather in Oddot, enter your dedicated `.qweatherapi.com` host, and provide your Ed25519 JWT credential or API key. Oddot connects only to your dedicated host and stores keys solely in macOS Keychain.

3. Verify connection · Confirm the third-party notice and click Connect and sync to validate dedicated-host reachability and Ed25519 JWT or API key authentication.

4. Query weather in Home chat · Check live city weather, hourly and multi-day forecasts, severe weather alerts, air quality and lifestyle indices directly in Home chat.

## Authentication and privacy

- Dedicated host and Ed25519 requirement: A console-assigned `.qweatherapi.com` dedicated host is mandatory, with official Ed25519 JWT signing preferred (console API keys are also supported). Private keys and tokens stay exclusively in macOS Keychain.
- Strictly read-only weather queries without reading device location history; only the cities or coordinates you ask about are transmitted.
- Quota usage follows the QWeather Console. Pause or disconnect anytime in details to clear local credentials, and revoke public keys or rotate credentials at https://console.qweather.com.
