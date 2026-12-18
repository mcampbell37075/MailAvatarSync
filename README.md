# MailAvatarSync

Version 1.2. The script filename is stable across versions; the version is recorded in its source.

Automatically add sender avatars and company logos to Apple Mail on macOS using AppleScript, Mail rules, and the Contacts app.

MailAvatarSync fills a gap in Apple Mail by retrieving images for senders and storing them as contact photos.

## Features

- Automatic processing of incoming messages through Mail rules.
- Gravatar lookup for common personal email providers.
- Logo.dev lookup for company domains.
- Best-effort normalization of Apple Hide My Email relay addresses.
- Company logo lookup for supported Sign in with Apple private relay addresses.
- Storage of both normalized and original relay addresses when adding contacts.
- Preservation of existing contact photos by default, including when attaching new sender addresses.
- Company-domain matching for organization cards and exact-address matching for personal and private relay senders.
- Per-user contact-processing lock to prevent overlapping script instances from creating duplicate cards.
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
- Existing contact photos are preserved by default; newly discovered sender addresses can still be added to matching cards without downloading an image.
- Company-domain matching is heuristic, not identity verification. The root-domain logic uses a limited list of public suffixes; unknown multi-part country-code domains are matched conservatively, and common shared hosting domains are excluded from grouping. Unlisted shared domains and custom personal domains may still be grouped as companies.
- Existing duplicate cards are not merged or deleted automatically. If multiple cards match the exact sender or multiple company cards match the sender domain, the script skips the message instead of creating another card or choosing a card arbitrarily. An unambiguous exact-address match takes precedence.
- Availability of images depends on the external providers. Review their terms and attribution requirements.
- v1.1 was tested on macOS 27.2.1 with one OpenAI relay message; logs confirmed domain resolution, logo download, and successful update of an existing contact. Other relay variants and full regression coverage remain unverified. v1.2's earlier automated regression suite passed on a macOS GitHub Actions runner. Live testing identified a Contacts filtered-query timeout; the bulk-query change requires a follow-up live Mail/Contacts test.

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

## Company contact deduplication (v1.2)

For normal company email, the script first checks the exact sender address (including the normalized/original equivalent for Hide My Email). If no exact match exists, it searches company cards for email addresses with the same company domain. For example, `alerts@example.com` and `statements@notify.example.com` can share a company contact. The new address is added to that contact; an existing image is preserved and no image download is needed.

Generic personal email providers and Sign in with Apple private relay senders remain exact-address-only. Domain matching only considers company cards, not personal cards that happen to contain an address at the same company. Matching by display name is intentionally avoided.

If you already have duplicate company cards, back up Contacts and review/merge them manually. Until there is a unique domain match, new addresses for that domain will be skipped and logged.

### Contacts query performance

During live v1.2 testing, Contacts timed out when evaluating a filtered company-card query on a database of 1,026 contacts. A single bulk read of contact IDs, company flags, and per-card email lists succeeded. The script now takes that lightweight snapshot, checks exact addresses locally first, and searches company domains only if there is no exact match. No per-card AppleEvents are needed during matching. It still refreshes the snapshot before an image-driven mutation, and only resolves the chosen contact for subsequent reads or writes.

Contacts AppleEvents have an explicit 15-second timeout per event, not a 15-second overall script deadline. A failed or malformed snapshot aborts processing rather than being interpreted as an empty contact list. Enable verbose logging to see snapshot timing, matching outcomes, and save stages.

### Concurrent Mail rule executions

Atomic directory creation provides a per-user lock across Mail rule processes. The lock is held for one sender at a time, including the Contacts search, download (if needed), and save. A competing invocation waits approximately 20 seconds, then logs a skip if the lock is still busy; reapply the rule to retry. This protects concurrent v1.2 processes on the same Mac, not other versions, manual Contacts edits, or remote iCloud writers.

A forcibly killed process can leave the lock directory behind. If logs consistently report a busy lock, first disable the Mail rule and confirm no MailAvatarSync process is running:

```sh
ps -axo pid,command | grep '[o]sascript.*MailAvatarSync'
```

Only after confirming all instances have stopped, remove the empty lock directory:

```sh
rmdir "$(/usr/bin/getconf DARWIN_USER_TEMP_DIR)/MailAvatarSync.lock"
```

Re-enable the rule and retry. Do not remove an active lock.

### Manual acceptance tests

Use a backup of Contacts and a narrowly scoped Mail rule. Test with controlled sender addresses, then restore the normal rule.

| Scenario | Expected result |
| --- | --- |
| Two distinct senders from the same company root domain, starting with no cards | One company card with both addresses and one photo |
| New address matching a unique company card with an existing photo | Add address; preserve photo; no avatar download |
| Repeat a message from a known sender | No duplicate card or email |
| Two company cards already matching a domain, with a new sender | Log ambiguity; no additional card; existing cards unchanged |
| Multiple cards matching the exact sender | Log ambiguity; no mutation |
| An exact sender match exists along with another company card for the domain | Use only the exact match |
| A personal card has a work address at the same domain | Do not append a different sender to that personal card |
| Two different generic personal email addresses | Match independently; do not group by provider |
| Sign in with Apple relay sender, including the previously tested encoded sender | Retain exact relay identity; resolve logo as in v1.1 |
| Existing Hide My Email contact found by original address | Reuse card and ensure both address variants are stored |
| Two concurrent rule runs for different new addresses at the same company | At most one new company card; both addresses if lock is acquired, otherwise log a retryable skip |
| Forcibly terminated run | Lock remains until safely cleared; subsequent runs skip instead of creating concurrent contacts |

## Automated regression tests

The pytest suite invokes the actual production AppleScript using `osacompile` and `osascript`. A small AppleScript driver is appended only to a temporary test copy; the installed script remains a single file. Contact selection runs against synthetic snapshots with the same three columns used by Contacts, and lock tests use pytest's own temporary directories. No live Contacts cards, Mail messages, Logo.dev token, or network avatar requests are needed.

Tests cover sender extraction, root domains, Hide My Email normalization (including two-label domains with two suffix components), supported private relay variants and rejection cases, exact/domain contact selection, ambiguous results, malformed or misaligned contact snapshots, a 1,026-card fixture, email aliases, a repeated-company-sender regression, and lock contention/reacquisition.

Run locally on a Mac from the repository root:

```sh
python3 -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements-dev.txt
python -m pytest -ra tests
```

Python 3.12 is used in CI. Non-macOS systems can collect the suite but skip AppleScript execution; skipped tests do not establish runtime correctness. GitHub Actions runs the suite on a macOS runner for pull requests and pushes to main.

Live Apple Mail rule dispatch, real Contacts queries/writes/sync, photo persistence, and avatar provider retrieval remain manual acceptance tests. The simulated persistence regression verifies decision logic, not Apple Contacts synchronization.
