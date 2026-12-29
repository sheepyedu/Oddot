# Ctrip Wendao

Read-only flight, hotel, attraction and itinerary search

Third-party connector. Verify the publisher and access scope to protect your privacy.

## Steps

![Ctrip Wendao](../../GuideImages/ctrip-wendao/en.svg)

1. Ctrip Wendao authorization · Sign in with your personal Ctrip account at https://www.ctrip.com/wendao/openclaw to generate and copy your personal authorization code (API token).

2. Oddot · Open Ctrip Wendao in Oddot and paste your personal authorization code. Oddot connects directly to Ctrip Wendao's official read-only API (https://wendao-skill-prod.ctrip.com) and stores the code only in macOS Keychain.

3. Verify connection · Confirm the third-party notice and click Connect and sync to verify connectivity and available travel search tools.

4. Plan itineraries in Home chat · Look up flight reference fares, hotel info, attraction recommendations and multi-day travel guides in Home chat. Actual reservations must be completed separately in the official Ctrip app.

## Read-only boundary and privacy

- 100% read-only with no booking: Supports flight, hotel, attraction and itinerary search only. Booking, payment, rebooking and cancellation are completely unsupported, and private order history or passenger IDs are never read.
- Your personal authorization code stays only in macOS Keychain and is subject to official rate limits; never share it publicly.
- Pause or disconnect anytime in details to clear the local code, and regenerate or revoke old codes on Ctrip's authorization page.
