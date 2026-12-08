# MailAvatarSync

Automatically add sender avatars and company logos to Apple Mail on macOS using AppleScript, Mail rules, and the Contacts app.

MailAvatarSync fills a gap in Apple Mail by retrieving images for senders and storing them as contact photos.

## Features

- Automatic processing of incoming messages through Mail rules.
- Gravatar lookup for common personal email providers.
- Logo.dev lookup for company domains.
- Best-effort normalization of Apple Hide My Email relay addresses.
- Storage of both normalized and original relay addresses when adding contacts.
- Preservation of existing contact photos.
- Automatic creation of company contact cards when an image is available.
- Image validation, PNG conversion, temporary-file cleanup, and configurable logging.

## Requirements

- macOS with Apple Mail, Contacts, and Script Editor.
- Internet access.
- A [Logo.dev](https://www.logo.dev/) publishable token for company logo lookup (optional for Gravatar-only use).
- Permission for the script to access Contacts.

## Installation

1. Download [MailAvatarSync.1.0.applescript](MailAvatarSync.1.0.applescript).
2. Open the downloaded file in Script Editor. Edit a local copy, not the repository file.
3. Set `logoDevToken` to your own Logo.dev token. If you do not want company logos, set `enableLogoLookup` to `false`. The default placeholder skips logo requests.
4. In Finder, use Go > Go to Folder to open `~/Library/Application Scripts/com.apple.mail/`. Create the folder if necessary.
5. Save the script there. If Mail does not list the plain-text AppleScript, save it as a compiled Script (.scpt) using Script Editor.
6. In Mail > Settings > Rules, add a rule with your preferred matching conditions and select **Run AppleScript** as its action. Choose the saved script.
7. Test with a small selection of messages before applying the rule broadly. Allow Contacts or Automation access if prompted.

Keep your configured copy outside version control. Never commit your actual token.

## Configuration

| Property | Default | Purpose |
| --- | --- | --- |
| `logoDevToken` | `YOUR_LOGO_DEV_TOKEN` | Your own Logo.dev publishable token |
| `enableGravatar` | true | Search Gravatar for common personal email providers |
| `enableLogoLookup` | true | Look up company logos when a token is configured |
| `enableLogging` | true | Enable diagnostic logging |
| `enableVerboseLogging` | false | Enable additional diagnostic details |

To inspect recent logs in Terminal:

```sh
log show --predicate 'eventMessage contains "MailAvatarSync"' --last 30m
```

## Privacy and limitations

- This script modifies your Contacts database and can create new contact cards, including for personal senders with a Gravatar. These changes may sync to your other devices. Back up Contacts before applying it broadly.
- Gravatar receives an MD5 hash of the normalized email address; Logo.dev receives the sender domain and your token. These requests disclose information to third-party services.
- Logs may include sender email addresses and contact names. Verbose logging is disabled by default.
- Hide My Email normalization is heuristic and may produce incorrect addresses in some cases. Domain extraction also uses a limited list of multi-part public suffixes.
- Existing contacts with photos are skipped, including alternate-address updates.
- Availability of images depends on the external providers. Review their terms and attribution requirements.
- The public v1.0 source has been reviewed for embedded credentials but the publication changes have not been runtime-tested on macOS.

## Attribution and license

Originally inspired by [Vlad Tvoeit's MailAvatarSync project](https://github.com/vladtvoeit/MailAvatarSync), substantially extended with company contact creation, Logo.dev integration, Hide My Email normalization, dual-address storage, and download avoidance.

Distributed under the [MIT License](LICENSE), retaining the upstream copyright notice.
