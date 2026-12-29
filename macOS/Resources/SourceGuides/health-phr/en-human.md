# Health & PHR

Local Mirobody, Apple Health, Garmin and lab report archive

Third-party connector. Verify the publisher and access scope to protect your privacy.

## Steps

![Health & PHR](../../GuideImages/health-phr/en.svg)

1. Prepare local health data · Run a self-hosted Mirobody PHR locally, or export Apple Health (`export.xml`), Garmin fitness archives and PDF/image physical exam reports to a local folder on your Mac.

2. Optional local OCR parsing · If you convert scanned lab reports to Markdown locally with MinerU before import, we recommend MinerU >= 4.5.3 with the `basic` profile, and always cross-check every value, unit and reference range against the original report.

3. Bind in Oddot · Open Health & PHR in Oddot, select your local folder or enter your local Mirobody endpoint (any token stays strictly in macOS Keychain), then click Connect and sync.

4. Organize personal trends · Review synced dates and record counts; only enable chat use if you want to summarize historical lab trends or prepare notes before a doctor visit.

## Privacy and medical disclaimer

- 100% local storage: health records and physical exam reports stay strictly on your Mac and are never uploaded to third-party health clouds.
- Excluded from automatic Dreaming by default for medical privacy; only searchable in chat if you explicitly turn on "Use in Oddot" (relevant excerpts may then be sent to your selected model).
- Not medical diagnosis: extracted values and summaries are strictly for personal health organization and do not constitute medical diagnosis, clinical advice or treatment plans; always verify against original reports and consult a qualified physician.
