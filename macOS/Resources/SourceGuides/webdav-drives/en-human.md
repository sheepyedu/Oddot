# WebDAV Drives

Read-only search via local OpenList or Quark WebDAV

Third-party connector. Verify the publisher and access scope to protect your privacy.

## Steps

![WebDAV Drives](../../GuideImages/webdav-drives/en.svg)

1. Run a local or LAN bridge · Deploy OpenList or a local Quark WebDAV bridge on your own Mac or LAN host. When mounting Aliyun Drive in OpenList, configure the recommended `api.oplist.org.cn` token endpoint inside OpenList.

2. Create a read-only user · Create a dedicated read-only WebDAV user inside your local OpenList or bridge and restrict its base path to the exact folders you want to search.

3. Bind in Oddot · Open WebDAV Drives in Oddot and enter your localhost or LAN WebDAV URL, subpath and read-only credentials. Credentials stay strictly in macOS Keychain.

4. Connect and search · Click Connect and sync to index directory listings and metadata, then read selected text documents on demand in Home chat.

## Safety and read-only boundary

- Connects only to your local or LAN OpenList or Quark WebDAV bridge; Oddot never uses unknown public relays and never asks for your cloud drive passwords directly.
- Strictly read-only: Oddot only lists and reads files and NEVER performs uploads, writes, renames, moves or deletions on your cloud drives.
- Pause or disconnect anytime in details to clear local credentials and cached directory listings, and disable the read-only account in OpenList anytime.
