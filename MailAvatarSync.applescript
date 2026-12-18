(*
   MailAvatarSync - Auto Avatar Fetcher for macOS Mail
   Version: 1.2

   Originally inspired by Vlad Tvoeit’s MailAvatarSync project, substantially extended to support automatic company contact creation, Logo.dev integration, Hide My Email normalization, dual-address storage, smarter lookup logic, and download avoidance.

   Installation:
   Save this script as "MailAvatarSync.applescript" to:
   ~/Library/Application Scripts/com.apple.mail/

   Usage:
   Add a Rule in Mail.app -> "Run AppleScript" -> Select "MailAvatarSync.applescript"

   Diagnostics (set enableVerboseLogging to true for troubleshooting):
   log show --predicate 'eventMessage CONTAINS "MailAvatarSync:"' --last 30m
*)

property scriptVersion : "1.2"
property logoDevToken : "YOUR_LOGO_DEV_TOKEN"
property logoProviderRoot : "https://img.logo.dev/"
property enableLogging : true
property enableVerboseLogging : false
property enableGravatar : true
property enableLogoLookup : true
-- Explicit opt-in: cannot reliably distinguish manually assigned photos from old Apple logos.
property replaceExistingRelayPhotos : false

using terms from application "Mail"
	on perform mail action with messages theMessages for rule theRule
		my debugLog("BEGIN v" & scriptVersion & "; message count=" & (count of theMessages))
		repeat with eachMessage in theMessages
			try
				my debugLog("MAIL: reading sender")
				set senderString to sender of eachMessage
				my debugLog("MAIL: sender read complete")
				set originalEmail to my extractEmail(senderString)
				my debugLog("MAIL: extracted sender=" & originalEmail)
				set theEmail to my normalizeHideMyEmail(originalEmail)
				set relayMessage to my isPrivateRelay(originalEmail)
				my debugLog("RELAY: detected=" & relayMessage)
				if relayMessage then
					set replyAddress to ""
					try
						my debugLog("MAIL: reading Reply-To")
						set replyAddress to reply to of eachMessage
						my debugLog("MAIL: Reply-To=" & (replyAddress as text))
					on error errMsg number errNum
						my debugLog("MAIL: Reply-To read failed " & errNum & ": " & errMsg)
					end try
					set theEmail to my resolvePrivateRelay(originalEmail, replyAddress)
					my debugLog("RELAY: resolved lookup=" & theEmail)
				end if
				set theName to my extractName(senderString)
				if theEmail is not "" and theEmail contains "@" then
					my processEmail(theName, theEmail, originalEmail, relayMessage)
				else
					my debugLog("Skipping message; no usable email extracted from sender: " & senderString)
				end if
			on error errMsg number errNum
				my logLog("Error processing message " & errNum & ": " & errMsg)
			end try
		end repeat
		my debugLog("END v" & scriptVersion)
	end perform mail action with messages
end using terms from

-- === Main Logic ===

on processEmail(theName, theEmail, originalEmail, relayMessage)
	-- Mail can launch multiple osascript processes. Serialize contact work across
	-- invocations, including the final lookup and save. Do not remove a lock we
	-- did not acquire.
	set lockPath to ""
	try
		set lockPath to my acquireContactLock()
		if lockPath is "" then return
		my processEmailLocked(theName, theEmail, originalEmail, relayMessage)
	on error errMsg number errNum
		if lockPath is not "" then my releaseContactLock(lockPath)
		my logLog("processEmail error " & errNum & ": " & errMsg)
		return
	end try
	my releaseContactLock(lockPath)
end processEmail

on processEmailLocked(theName, theEmail, originalEmail, relayMessage)
	set avatarPath to ""
	try
		set identityParts to my contactLookupIdentity(theEmail, originalEmail, relayMessage)
		set lookupEmail to item 1 of identityParts
		set companyDomain to item 2 of identityParts
		set allowReplace to relayMessage and replaceExistingRelayPhotos
		set matchResult to my findContactMatch(lookupEmail, originalEmail, companyDomain)
		set targetPerson to item 1 of matchResult
		if item 2 of matchResult then return
		if targetPerson is not missing value then
			-- Attach new sender addresses even when the card already has a photo.
			my ensureContactEmails(targetPerson, lookupEmail, originalEmail)
			my debugLog("CONTACTS: reading existing image")
			with timeout of 15 seconds
				tell application "Contacts" to set hasImage to (image of targetPerson) is not missing value
			end timeout
			if hasImage and not allowReplace then
				my debugLog("CONTACTS: existing photo preserved; skipping avatar download")
				return
			end if
		end if
		set avatarPath to my findAvatar(theEmail)
		if avatarPath is "" then return
		set imgData to (read (POSIX file avatarPath) as picture)
		-- Recheck before mutation, including changes made by Contacts or sync
		-- during the image download.
		set matchResult to my findContactMatch(lookupEmail, originalEmail, companyDomain)
		set targetPerson to item 1 of matchResult
		if item 2 of matchResult then
			my deleteFileIfExists(avatarPath)
			return
		end if
		if targetPerson is not missing value then
			my ensureContactEmails(targetPerson, lookupEmail, originalEmail)
			with timeout of 15 seconds
				tell application "Contacts"
					if (image of targetPerson) is missing value or allowReplace then
						my debugLog("CONTACTS: setting existing image")
						set image of targetPerson to imgData
						my debugLog("CONTACTS: saving existing contact")
						save
						my logLog("Updated photo for existing contact: " & name of targetPerson)
					end if
				end tell
			end timeout
		else
			if theName is "" then set theName to theEmail
			my debugLog("CONTACTS: creating new company contact")
			with timeout of 15 seconds
				tell application "Contacts"
					set newPerson to make new person with properties {organization:theName, company:true, first name:"", last name:""}
					make new email at end of emails of newPerson with properties {label:"work", value:lookupEmail}
					if originalEmail is not lookupEmail then
						make new email at end of emails of newPerson with properties {label:"other", value:originalEmail}
					end if
					set image of newPerson to imgData
					my debugLog("CONTACTS: saving new contact")
					save
					my logLog("Created new company contact: " & theName)
				end tell
			end timeout
		end if
	on error errMsg number errNum
		my logLog("Contact processing error " & errNum & ": " & errMsg)
	end try
	if avatarPath is not "" then my deleteFileIfExists(avatarPath)
end processEmailLocked

-- Keep inferred relay lookup addresses separate from contact identities.
on contactLookupIdentity(theEmail, originalEmail, relayMessage)
	if relayMessage then return {originalEmail, ""}
	return {theEmail, my companyMatchDomain(theEmail)}
end contactLookupIdentity

-- Return {person or missing value, ambiguous?}. A failed Contacts query
-- propagates to the caller: an error must never be interpreted as no match.
on findContactMatch(lookupEmail, originalEmail, companyDomain)
	-- Contacts' filtered collection queries can hang even when bulk reads
	-- succeed. Capture three aligned property lists in one AppleEvent.
	my debugLog("CONTACTS: bulk snapshot starting")
	set startedAt to current date
	with timeout of 15 seconds
		tell application "Contacts"
			set contactData to {id, company, value of emails} of every person
		end tell
	end timeout
	my debugLog("CONTACTS: bulk snapshot received; elapsed seconds=" & ((current date) - startedAt))
	set matchResult to my selectContactMatch(lookupEmail, originalEmail, companyDomain, contactData)
	set matchedID to item 1 of matchResult
	if matchedID is missing value then return matchResult
	-- Only resolve the selected card in Contacts, not every candidate.
	with timeout of 15 seconds
		tell application "Contacts" to set targetPerson to person id matchedID
	end timeout
	return {targetPerson, false}
end findContactMatch

-- The real Contacts snapshot and offline test fixtures use the same format:
-- {list of IDs, list of company flags, list of per-card email lists}.
-- Validate the entire snapshot before selecting any card. A malformed snapshot
-- is an error, never permission to create another card.
on selectContactMatch(lookupEmail, originalEmail, companyDomain, contactData)
	if (class of contactData) is not list then error "Invalid Contacts snapshot: expected list"
	if (count of contactData) is not 3 then error "Invalid Contacts snapshot: expected three columns"
	set contactIDs to item 1 of contactData
	set companyFlags to item 2 of contactData
	set emailLists to item 3 of contactData
	if (class of contactIDs) is not list or (class of companyFlags) is not list or (class of emailLists) is not list then error "Invalid Contacts snapshot: expected list columns"
	set cardCount to count of contactIDs
	if (count of companyFlags) is not cardCount or (count of emailLists) is not cardCount then error "Invalid Contacts snapshot: misaligned columns"
	my debugLog("CONTACTS: matching snapshot; cards=" & cardCount)
	set exactIDs to {}
	repeat with cardIndex from 1 to cardCount
		set cardID to item cardIndex of contactIDs
		set companyFlag to item cardIndex of companyFlags
		set cardEmails to item cardIndex of emailLists
		if (class of cardID) is not text or cardID is "" then error "Invalid Contacts snapshot: missing card identifier"
		if (class of companyFlag) is not boolean then error "Invalid Contacts snapshot: invalid company flag"
		if cardEmails is missing value then set cardEmails to {}
		if (class of cardEmails) is not list then error "Invalid Contacts snapshot: expected per-card email list"
		-- Use exact list membership, not a substring search across addresses.
		ignoring case
			if cardEmails contains lookupEmail or cardEmails contains originalEmail then
				if exactIDs does not contain cardID then set end of exactIDs to cardID
			end if
		end ignoring
	end repeat
	-- Exact addresses take precedence even if several domain candidates exist.
	if (count of exactIDs) > 1 then
		my logLog("CONTACTS: multiple exact matches; skipped")
		return {missing value, true}
	end if
	if (count of exactIDs) is 1 then
		my debugLog("CONTACTS: exact address match")
		return {item 1 of exactIDs, false}
	end if
	if companyDomain is "" then return {missing value, false}
	set domainIDs to {}
	-- The common exact-match case avoids the domain scan altogether.
	repeat with cardIndex from 1 to cardCount
		if item cardIndex of companyFlags then
			set cardID to item cardIndex of contactIDs
			set cardEmails to item cardIndex of emailLists
			if cardEmails is not missing value then
				repeat with candidateEmail in cardEmails
					ignoring case
						if my companyMatchDomain(contents of candidateEmail) is companyDomain then
							if domainIDs does not contain cardID then set end of domainIDs to cardID
							exit repeat
						end if
					end ignoring
				end repeat
			end if
			if (count of domainIDs) > 1 then
				my logLog("CONTACTS: multiple company domain matches; skipped: " & companyDomain)
				return {missing value, true}
			end if
		end if
	end repeat
	if (count of domainIDs) is 1 then
		my debugLog("CONTACTS: company domain match: " & companyDomain)
		return {item 1 of domainIDs, false}
	end if
	my debugLog("CONTACTS: no match")
	return {missing value, false}
end selectContactMatch

-- No network or shell calls per stored address during domain matching.
-- Reuse the logo root-domain heuristic, but do not collapse unknown
-- multi-part country-code suffixes or common shared hosting domains.
on companyMatchDomain(emailAddress)
	if emailAddress is missing value then return ""
	set addressParts to my splitText(emailAddress as text, "@")
	if (count of addressParts) is not 2 then return ""
	set fullDomain to item 2 of addressParts
	if fullDomain is "" then return ""
	if fullDomain is in {"privaterelay.appleid.com", "private.icloud.com"} then return ""
	set domainParts to my splitText(fullDomain, ".")
	if (count of domainParts) < 2 then return ""
	set rootName to my rootDomain(fullDomain)
	if my isGeneric(rootName) then return ""
	if rootName is in {"appleid.com", "onmicrosoft.com", "github.io", "wordpress.com", "blogspot.com", "sendgrid.net", "mailgun.org", "amazonses.com"} then return ""
	if (count of domainParts) > 2 and (length of (item -1 of domainParts)) is 2 then
		set lastTwo to (item -2 of domainParts) & "." & (item -1 of domainParts)
		if lastTwo is not in {"co.uk", "org.uk", "ac.uk", "gov.uk", "co.jp", "com.au", "net.au", "org.au", "co.nz"} then return fullDomain
	end if
	return rootName
end companyMatchDomain

on ensureContactEmails(targetPerson, lookupEmail, originalEmail)
	my debugLog("CONTACTS: checking existing addresses")
	with timeout of 15 seconds
		tell application "Contacts"
			set existingEmails to value of emails of targetPerson
			set newEmails to my missingContactEmails(existingEmails, lookupEmail, originalEmail)
			repeat with addressToAdd in newEmails
				make new email at end of emails of targetPerson with properties {label:"other", value:(contents of addressToAdd)}
			end repeat
			if newEmails is not {} then
				my debugLog("CONTACTS: saving new sender addresses")
				save
				my logLog("Added sender address to existing contact: " & name of targetPerson)
			end if
		end tell
	end timeout
end ensureContactEmails

on missingContactEmails(existingEmails, lookupEmail, originalEmail)
	set newEmails to {}
	repeat with addressToAdd in {lookupEmail, originalEmail}
		set addressText to contents of addressToAdd
		if addressText is not "" and existingEmails does not contain addressText and newEmails does not contain addressText then
			set end of newEmails to addressText
		end if
	end repeat
	return newEmails
end missingContactEmails

-- mkdir is atomic across processes. The per-user temporary directory keeps
-- unrelated users isolated. Bounded waiting avoids hanging Mail indefinitely.
on acquireContactLock()
	set tempRoot to do shell script "/usr/bin/getconf DARWIN_USER_TEMP_DIR"
	if tempRoot is "" then error "Could not determine user temporary directory"
	return my acquireLockAt(tempRoot & "/MailAvatarSync.lock", 40, 0.5)
end acquireContactLock

-- Explicit path and retry limits permit isolated contention tests.
on acquireLockAt(lockPath, attemptCount, retryDelay)
	repeat attemptCount times
		set lockStatus to do shell script "if /bin/mkdir -m 700 " & quoted form of lockPath & " 2>/dev/null; then echo acquired; elif test -d " & quoted form of lockPath & "; then echo busy; else echo failed; fi"
		if lockStatus is "acquired" then return lockPath
		if lockStatus is "failed" then error "Could not create contact lock"
		delay retryDelay
	end repeat
	my logLog("CONTACTS: lock busy; skipped message (retry later)")
	return ""
end acquireLockAt

on releaseContactLock(lockPath)
	try
		do shell script "/bin/rmdir " & quoted form of lockPath
	on error
		my logLog("CONTACTS: could not release lock; manual cleanup may be required")
	end try
end releaseContactLock

-- === Avatar Fetching Strategy ===

on findAvatar(emailAddr)
	try
		set domainPart to my extractDomain(emailAddr)
		my debugLog("AVATAR: lookup domain=" & domainPart)
		if domainPart is "" then return ""
		if enableGravatar then
			-- Personal/free-provider addresses may have useful Gravatars.
			-- Company domains usually should go straight to Logo.dev.
			if my shouldTryGravatar(domainPart) then
				set md5Hash to my getMD5(emailAddr)
				set gravatarUrl to "https://www.gravatar.com/avatar/" & md5Hash & "?d=404&s=256"
				my debugLog("AVATAR: requesting Gravatar")
				set p to my downloadImage(gravatarUrl)
				if p is not "" then return p
			end if
		end if
		if enableLogoLookup then
			-- Do not request company logos for generic email providers.
			if my isGeneric(domainPart) then return ""
			if logoDevToken is "" or logoDevToken is "YOUR_LOGO_DEV_TOKEN" then
				my debugLog("AVATAR: Logo.dev token not configured")
				return ""
			end if
			set logoUrl to logoProviderRoot & domainPart & "?token=" & logoDevToken
			my debugLog("AVATAR: requesting Logo.dev for " & domainPart)
			set p2 to my downloadImage(logoUrl)
			if p2 is not "" then return p2
		end if
		return ""
	on error errMsg number errNum
		my logLog("findAvatar error " & errNum & ": " & errMsg)
		return ""
	end try
end findAvatar

on downloadImage(urlStr)
	set tmpFile to ""
	try
		-- Avoid logging request URLs, which may contain API credentials.
		set tmpFile to do shell script "mktemp -t avatar_dl"
		-- -L follows redirects, -s is silent, -f fails on HTTP errors, --max-time prevents hanging.
		do shell script "curl -L -s -f --max-time 10 " & quoted form of urlStr & " -o " & quoted form of tmpFile
		my debugLog("DOWNLOAD: HTTP request completed")
		set mimeType to do shell script "file -b --mime-type " & quoted form of tmpFile
		if mimeType does not start with "image/" then
			my debugLog("Rejected non-image response: " & mimeType)
			my deleteFileIfExists(tmpFile)
			return ""
		end if
		set fSize to (do shell script "stat -f%z " & quoted form of tmpFile) as integer
		if fSize < 500 then
			my debugLog("Rejected tiny image response: " & fSize & " bytes")
			my deleteFileIfExists(tmpFile)
			return ""
		end if
		-- Convert/normalize to PNG for Contacts.app compatibility.
		set pngFile to tmpFile & ".png"
		do shell script "sips -s format png --resampleHeightWidthMax 256 " & quoted form of tmpFile & " --out " & quoted form of pngFile & " >/dev/null 2>&1"
		my deleteFileIfExists(tmpFile)
		return pngFile
	on error errMsg number errNum
		if tmpFile is not "" then my deleteFileIfExists(tmpFile)
		my debugLog("DOWNLOAD: failed; error number=" & errNum)
		return ""
	end try
end downloadImage

-- === Utilities ===

on isPrivateRelay(emailAddress)
	set e to my lowercaseText(emailAddress)
	return (e ends with "@privaterelay.appleid.com") or (e ends with "@private.icloud.com")
end isPrivateRelay

-- Accept an encoded Reply-To on a supported relay domain when the full sender
-- address matches or the opaque sender identifier matches its suffix.
-- Never use the inferred address for delivery.
on resolvePrivateRelay(senderAddress, replyAddress)
	try
		set senderAddress to my lowercaseText(senderAddress)
		set replyAddress to my lowercaseText(my extractEmail(replyAddress))
		if not my isPrivateRelay(replyAddress) then
			my debugLog("RELAY: rejected: Reply-To missing or not on supported relay domain")
			return ""
		end if
		set senderID to item 1 of my splitText(senderAddress, "@")
		set relayParts to my splitText(replyAddress, "@")
		if (count of relayParts) is not 2 then
			my debugLog("RELAY: rejected: invalid Reply-To address structure")
			return ""
		end if
		if item 2 of relayParts is not item 2 of my splitText(senderAddress, "@") then
			my debugLog("RELAY: rejected: relay domains differ")
			return ""
		end if
		set encodedParts to my splitText(item 1 of relayParts, "_at_")
		if (count of encodedParts) is not 2 then
			my debugLog("RELAY: rejected: missing or ambiguous _at_ delimiter")
			return ""
		end if
		set bits to my splitText(item 2 of encodedParts, "_")
		if (count of bits) < 4 then
			my debugLog("RELAY: rejected: too few encoded domain components")
			return ""
		end if
		-- Mail may expose the full encoded relay address as both Sender and Reply-To.
		-- Accept an exact address match, or the original opaque-ID match.
		if senderAddress is replyAddress then
			my debugLog("RELAY: encoded sender matches Reply-To")
		else if item -2 of bits is senderID then
			my debugLog("RELAY: opaque sender identifier matches Reply-To")
		else
			my debugLog("RELAY: rejected: opaque sender identifier mismatch")
			return ""
		end if
		set domainText to my joinItems(items 1 thru -3 of bits, ".")
		-- Strict hostname validation; reject malformed domains and URL metacharacters.
		do shell script "printf %s " & quoted form of domainText & " | grep -Eq " & quoted form of "^([a-z0-9]([a-z0-9-]*[a-z0-9])?\\.)+[a-z]{2,63}$"
		my debugLog("RELAY: validated domain=" & domainText)
		set rootName to my rootDomain(domainText)
		my debugLog("RELAY: root domain=" & rootName)
		if rootName is in {"appleid.com", "icloud.com"} then
			my debugLog("RELAY: rejected: decoded domain is Apple relay")
			return ""
		end if
		if my isGeneric(rootName) then
			my debugLog("RELAY: rejected: decoded domain is generic provider")
			return ""
		end if
		return "relay-lookup@" & domainText
	on error errMsg number errNum
		my debugLog("RELAY: resolution error " & errNum & ": " & errMsg)
		return ""
	end try
end resolvePrivateRelay

on splitText(inputText, delimiterText)
	set previousDelimiters to AppleScript's text item delimiters
	try
		set AppleScript's text item delimiters to delimiterText
		set resultItems to text items of inputText
		set AppleScript's text item delimiters to previousDelimiters
		return resultItems
	on error errorMessage number errorNumber
		set AppleScript's text item delimiters to previousDelimiters
		error errorMessage number errorNumber
	end try
end splitText

on extractEmail(s)
	try
		if s contains "<" then
			set oldDelims to AppleScript's text item delimiters
			set AppleScript's text item delimiters to {"<", ">"}
			try
				set res to text item 2 of s
			on error
				set res to s
			end try
			set AppleScript's text item delimiters to oldDelims
			return my trimText(res)
		else
			return my trimText(s)
		end if
	on error errMsg number errNum
		my logLog("extractEmail error " & errNum & ": " & errMsg)
		return ""
	end try
end extractEmail

on normalizeHideMyEmail(theEmail)
	try
		if theEmail ends with "@icloud.com" and theEmail contains "_at_" then
			set oldDelims to AppleScript's text item delimiters
			set AppleScript's text item delimiters to "@"
			set localPart to text item 1 of theEmail
			set AppleScript's text item delimiters to "_at_"
			set mailboxPart to text item 1 of localPart
			set domainAndJunk to text item 2 of localPart
			set AppleScript's text item delimiters to "_"
			set bits to text items of domainAndJunk
			set AppleScript's text item delimiters to oldDelims
			-- Apple Hide My Email relay addresses appear to append two random suffix parts.
			-- Example: mail_zillow_com_abc123_def456 -> mail.zillow.com
			if (count of bits) ≥ 4 then
				set domainBits to items 1 thru -3 of bits
			else if (count of bits) ≥ 3 then
				set domainBits to items 1 thru 3 of bits
			else
				return theEmail
			end if
			set decodedDomain to my joinItems(domainBits, ".")
			return mailboxPart & "@" & decodedDomain
		end if
	on error errMsg number errNum
		my logLog("normalizeHideMyEmail error " & errNum & ": " & errMsg)
	end try
	return theEmail
end normalizeHideMyEmail

on extractName(s)
	try
		if s contains "<" then
			set oldDelims to AppleScript's text item delimiters
			set AppleScript's text item delimiters to "<"
			set res to text item 1 of s
			set AppleScript's text item delimiters to oldDelims
			return my trimText(res)
		else
			return my trimText(s)
		end if
	on error
		return ""
	end try
end extractName

on extractDomain(e)
	try
		if e does not contain "@" then return ""
		set oldDelims to AppleScript's text item delimiters
		set AppleScript's text item delimiters to "@"
		set fullDomain to text item -1 of e
		set AppleScript's text item delimiters to oldDelims
		set fullDomain to my trimText(fullDomain)
		set fullDomain to my lowercaseText(fullDomain)
		return my rootDomain(fullDomain)
	on error errMsg number errNum
		my logLog("extractDomain error " & errNum & ": " & errMsg)
		return ""
	end try
end extractDomain

on rootDomain(d)
	set oldDelims to AppleScript's text item delimiters
	set AppleScript's text item delimiters to "."
	set parts to text items of d
	set AppleScript's text item delimiters to oldDelims
	if (count of parts) < 2 then return d
	set lastTwo to (item -2 of parts) & "." & (item -1 of parts)
	set specialSuffixes to {"co.uk", "org.uk", "ac.uk", "gov.uk", "co.jp", "com.au", "net.au", "org.au", "co.nz"}
	if lastTwo is in specialSuffixes and (count of parts) ≥ 3 then
		return (item -3 of parts) & "." & lastTwo
	end if
	return lastTwo
end rootDomain

on shouldTryGravatar(domainPart)
	set gravatarDomains to {"gmail.com", "icloud.com", "me.com", "mac.com", "outlook.com", "hotmail.com", "live.com", "msn.com", "yahoo.com", "aol.com", "proton.me", "protonmail.com", "fastmail.com", "hey.com", "mail.com", "gmx.com", "zoho.com", "yandex.ru", "mail.ru", "bk.ru", "inbox.ru"}
	return domainPart is in gravatarDomains
end shouldTryGravatar

on isGeneric(domainPart)
	if domainPart is "" then return true
	set genericDomains to {"gmail.com", "icloud.com", "me.com", "mac.com", "outlook.com", "hotmail.com", "live.com", "msn.com", "yahoo.com", "aol.com", "proton.me", "protonmail.com", "fastmail.com", "hey.com", "mail.com", "gmx.com", "zoho.com", "yandex.ru", "mail.ru", "bk.ru", "inbox.ru"}
	return domainPart is in genericDomains
end isGeneric

on getMD5(s)
	set cleanStr to my lowercaseText(my trimText(s))
	return do shell script "md5 -q -s " & quoted form of cleanStr
end getMD5

on trimText(s)
	return do shell script "printf %s " & quoted form of s & " | xargs"
end trimText

on lowercaseText(s)
	return do shell script "printf %s " & quoted form of s & " | tr '[:upper:]' '[:lower:]'"
end lowercaseText

on joinItems(theItems, theDelimiter)
	set oldDelims to AppleScript's text item delimiters
	set AppleScript's text item delimiters to theDelimiter
	set joinedText to theItems as text
	set AppleScript's text item delimiters to oldDelims
	return joinedText
end joinItems

on deleteFileIfExists(posixPath)
	try
		do shell script "rm -f " & quoted form of posixPath
	end try
end deleteFileIfExists

on debugLog(msg)
	if enableVerboseLogging then my logLog(msg)
end debugLog

on logLog(msg)
	if enableLogging then
		do shell script "/usr/bin/logger -t MailAvatarSync " & quoted form of ("MailAvatarSync: " & msg)
	end if
end logLog
