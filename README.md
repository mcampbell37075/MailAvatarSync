# MailAvatarSync

Version 1.1. The script filename is stable across versions; the version is recorded in its source.

Automatically add sender avatars and company logos to Apple Mail on macOS using AppleScript, Mail rules, and the Contacts app.

MailAvatarSync fills a gap in Apple Mail by retrieving images for senders and storing them as contact photos.

## Features

- Automatic processing of incoming messages through Mail rules.
- Gravatar lookup for common personal email providers.
- Logo.dev lookup for company domains.
- Best-effort normalization of Apple Hide My Email relay addresses.
- Company logo lookup for supported Sign in with Apple private relay addresses.
- Storage of both normalized and original relay addresses when adding contacts.
- Preservation of existing contact photos by default.
- Automatic creation of company contact cards when an image is available.
- Image validation, PNG conversion, temporary-file cleanup, and configurable logging.

## Requirements

- macOS with Apple Mail, Contacts, and Script Editor.
- Internet access.
- A [Logo.dev](https://www.logo.dev/) publishable token for company logo lookup (optional for Gravatar-only use).
- Permission for the script to access Contacts.

## Installation

1. Download [MailAvatarSync.applescript](MailAvatarSync.applescript).
2. Open the downloaded file in Script Editor. Edit a local copy, not the repository file.
3. Set `logoDevToken` to your own Logo.dev token. If you do not want company logos, set `enableLogoLookup` to `false`. The default placeholder skips logo requests.
4. In Finder, use Go > Go to Folder to open `~/Library/Application Scripts/com.apple.mail/`. Create the folder if necessary.
5. Save the script there. If Mail does not list the plain-text AppleScript, save it as a compiled Script (.scpt) using Script Editor.
6. In Mail > Settings > Rules, add a rule with your preferred matching conditions and select **Run AppleScript** as its action. Choose the saved script.
7. Test with a small selection of messages before applying the rule broadly. Allow Contacts or Automation access if prompted.

Keep your configured copy outside version control. Never commit your actual token.

**Upgrading from v1.0:** The script is now named `MailAvatarSync.applescript`. Disable the existing rule while replacing the script, restore your local token, and select the new filename in the rule before re-enabling it. Do not run both versions concurrently.

## Configuration

| Property | Default | Purpose |
| --- | --- | --- |
| `logoDevToken` | `YOUR_LOGO_DEV_TOKEN` | Your own Logo.dev publishable token |
| `enableGravatar` | true | Search Gravatar for common personal email providers |
| `enableLogoLookup` | true | Look up company logos when a token is configured |
| `enableLogging` | true | Enable diagnostic logging |
| `enableVerboseLogging` | false | Enable detailed execution-stage logging |
| `replaceExistingRelayPhotos` | false | Opt in to replacing existing photos for supported relay contacts (including manually assigned photos) |

To inspect recent logs in Terminal:

```sh
log show --predicate 'eventMessage CONTAINS "MailAvatarSync:"' --last 30m
```

To troubleshoot a specific message, temporarily enable `enableVerboseLogging`, narrow the rule to that sender, and run:

```sh
log stream --level debug --style compact \
  --predicate 'eventMessage CONTAINS "MailAvatarSync:"'
```

Reapply the rule to the selected message. Disable verbose logging again when finished. Redact addresses and contact names before sharing logs.

## Privacy and limitations

- This script modifies your Contacts database and can create new contact cards, including for personal senders with a Gravatar. These changes may sync to your other devices. Back up Contacts before applying it broadly.
- Gravatar receives an MD5 hash of the normalized email address; Logo.dev receives the sender domain and your token. These requests disclose information to third-party services.
- Logs may include sender email addresses and contact names. Verbose logging is disabled by default.
- Hide My Email normalization is heuristic and may produce incorrect addresses in some cases. Domain extraction also uses a limited list of multi-part public suffixes.
- Existing contacts with photos are skipped by default, including alternate-address updates.
- Availability of images depends on the external providers. Review their terms and attribution requirements.
- v1.1 was tested on macOS 27.2.1 with one OpenAI relay message; logs confirmed domain resolution, logo download, and successful update of an existing contact. Other relay variants and full regression coverage remain unverified.

## Attribution and license

Originally inspired by [Vlad Tvoeit's MailAvatarSync project](https://github.com/vladtvoeit/MailAvatarSync), substantially extended with company contact creation, Logo.dev integration, Hide My Email normalization, dual-address storage, and download avoidance.

Distributed under the [MIT License](LICENSE), retaining the upstream copyright notice.


## Apple private relay (v1.1)

For sender addresses at `privaterelay.appleid.com` or `private.icloud.com`, the script inspects Reply-To. It accepts an encoded domain only when the relay domains match and either the full addresses are identical or the opaque sender identifier matches, then uses the inferred organization domain for logo lookup. The actual sender address remains the contact email; no inferred mailbox is saved. Missing or malformed Reply-To addresses are skipped rather than fetching Apple's logo.

Existing photos remain protected by default. To correct an individual contact, select it in Contacts, choose **Card > Clear Custom Image**, then reapply the Mail rule to a matching message. The advanced setting `replaceExistingRelayPhotos` (default false) permits replacing existing relay contact photos, including manually assigned ones. It does not identify Apple logos and will download again on subsequent matching messages while enabled. Leave it off unless deliberately using a narrowly scoped rule.

### Manual acceptance tests

- Sender `example123@privaterelay.appleid.com`, Reply-To `noreply_at_tm_openai_com_example123_370d509c@privaterelay.appleid.com`: resolve logo domain `openai.com`; store only the actual relay sender.
- Repeat with both addresses using `private.icloud.com`: same expected behavior.
- Missing Reply-To, mismatched sender identifier, mismatched relay domain or malformed encoded domain: no download or contact mutation.
- Existing relay contact with photo: preserve by default. Remove its photo and reapply rule: update existing contact rather than creating a duplicate.
- Normal company senders, personal Gravatar senders and existing Hide My Email cases: verify unchanged behavior.

Reply-To inference is heuristic, not sender authentication. Logos are not identity verification. Only the matching fully encoded Sender/Reply-To scenario has been runtime-verified; other cases below remain manual acceptance tests.

- Regression case: Mail exposes the same fully encoded relay address as both Sender and Reply-To. Accept the exact match, resolve the organization domain, and retain the address exposed by Mail as the contact lookup key. A different encoded sender address must still be rejected.
