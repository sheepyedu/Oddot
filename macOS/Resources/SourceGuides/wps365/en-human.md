# WPS 365

Enterprise cloud document index and calendar (admin auth)

Third-party connector. Verify the publisher and access scope to protect your privacy.

## Steps

![WPS 365](../../GuideImages/wps365/en.svg)

1. Confirm enterprise tier · WPS 365 Open API access for cloud documents and calendars requires an eligible enterprise plan with Open Platform privileges; personal free accounts usually do not include these scopes.

2. Admin authorization · Ask your enterprise admin to register or approve an internal app on WPS Open Platform (`open.wps.cn`) with least-privilege read scopes for document metadata and calendar events.

3. Bind in Oddot · Open WPS 365 in Oddot and enter the approved app credentials or complete enterprise OAuth sign-in. All tokens stay strictly in macOS Keychain.

4. Connect and sync · Click Connect and sync to index recent cloud document metadata and calendar schedules; detailed document contents are fetched only on demand in chat.

## Permissions and privacy

- Strictly honors WPS 365 enterprise ACLs and visibility policies; never bypasses enterprise DLP controls or scrapes unauthorized files.
- Refreshes document index and calendar entries every 20 minutes while Oddot runs. When "Use in Oddot" is enabled, synced records may be sent to your selected model; follow your company's security rules.
- Pause or disconnect anytime in details to clear local credentials and cache, and revoke the app in the WPS 365 Admin Console.
