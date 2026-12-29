# DingTalk

Organization tasks, calendar and document index (admin auth)

Third-party connector. Verify the publisher and access scope to protect your privacy.

## Steps

![DingTalk](../../GuideImages/dingtalk/en.svg)

1. Organization admin approval · Ask your organization admin to create or approve an internal app in the DingTalk Open Platform (`open.dingtalk.com`) with least-privilege read scopes for tasks, calendar and document index APIs.

2. Obtain credentials · Receive the approved app credentials (AppKey / AppSecret or OAuth entry) from your admin and verify that your account is within the authorized scope.

3. Bind in Oddot · Open DingTalk in Oddot, paste the credentials or finish organization OAuth sign-in. Credentials are stored strictly in macOS Keychain.

4. Connect and sync · Click Connect and sync to fetch your assigned tasks, calendar events and recent document index via the official DingTalk Open API, then verify item counts and timestamp.

## Permissions and privacy

- Follows organization policies strictly: accesses only admin-approved scopes via official DingTalk APIs, without scraping desktop client databases or personal chats.
- Refreshes every 20 minutes while Oddot runs. When "Use in Oddot" is enabled, synced work metadata may be sent to your selected model; follow your company's data governance rules.
- Pause or disconnect anytime in details to clear local credentials and snapshots, and revoke app access in the DingTalk Admin Console.
