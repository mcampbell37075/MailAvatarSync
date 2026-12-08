(*
   MailAvatarSync - Auto Avatar Fetcher for macOS Mail
   Version: 1.1

   Originally inspired by Vlad Tvoeit’s MailAvatarSync project, substantially extended to support automatic company contact creation, Logo.dev integration, Hide My Email normalization, dual-address storage, smarter lookup logic, and download avoidance.

   Installation:
   Save this script as "MailAvatarSync.applescript" to:
   ~/Library/Application Scripts/com.apple.mail/

   Usage:
   Add a Rule in Mail.app -> "Run AppleScript" -> Select "MailAvatarSync.applescript"

   Diagnostics (set enableVerboseLogging to true for troubleshooting):
   log show --predicate 'eventMessage CONTAINS "MailAvatarSync:"' --last 30m
*)

property scriptVersion : "1.1"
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
	try
		set lookupEmail to theEmail
		if relayMessage then set lookupEmail to originalEmail
		set allowReplace to relayMessage and replaceExistingRelayPhotos
		my debugLog("CONTACTS: checking existing image for " & lookupEmail)
		if not allowReplace and my contactAlreadyHasImage(lookupEmail) then
			my debugLog("Contact already has image. Skipping: " & theEmail)
			return
		end if
		my debugLog("CONTACTS: image check complete; starting avatar lookup")
		set avatarPath to my findAvatar(theEmail)
		if avatarPath is "" then
			my debugLog("AVATAR: no usable image returned")
			return
		end if
		my debugLog("AVATAR: download complete; reading image")
		try
			set imgData to (read (POSIX file avatarPath) as picture)
		on error errMsg number errNum
			my logLog("Could not read avatar image " & errNum & ": " & errMsg)
			my deleteFileIfExists(avatarPath)
			return
		end try
		try
			tell application "Contacts"
				my debugLog("CONTACTS: starting update lookup")
				set foundPeople to (every person whose value of emails contains lookupEmail)
				my debugLog("CONTACTS: update lookup complete; matches=" & (count of foundPeople))
				if foundPeople is not {} then
					set targetPerson to item 1 of foundPeople
					my addEmailIfMissing(targetPerson, originalEmail)
					if (image of targetPerson) is missing value or allowReplace then
						my debugLog("CONTACTS: setting existing image")
						set image of targetPerson to imgData
						my debugLog("CONTACTS: saving existing contact")
						save
						my logLog("Updated photo for existing contact: " & name of targetPerson)
					end if
				else
					if theName is "" then set theName to theEmail
					my debugLog("CONTACTS: creating contact")
					set newPerson to make new person with properties {organization:theName, company:true, first name:"", last name:""}
					make new email at end of emails of newPerson with properties {label:"work", value:lookupEmail}
					if not relayMessage and originalEmail is not theEmail then
						make new email at end of emails of newPerson with properties {label:"other", value:originalEmail}
					end if
					my debugLog("CONTACTS: setting new image")
					set image of newPerson to imgData
					my debugLog("CONTACTS: saving new contact")
					save
					my logLog("Created new company contact: " & theName)
				end if
			end tell
		on error errMsg number errNum
			my logLog("Contacts error " & errNum & ": " & errMsg)
		end try
		my deleteFileIfExists(avatarPath)
	on error errMsg number errNum
		my logLog("processEmail error " & errNum & ": " & errMsg)
	end try
end processEmail

on contactAlreadyHasImage(theEmail)
	try
		tell application "Contacts"
			my debugLog("CONTACTS: starting image-check lookup")
			set foundPeople to (every person whose value of emails contains theEmail)
			my debugLog("CONTACTS: image-check lookup complete; matches=" & (count of foundPeople))
			if foundPeople is not {} then
				set targetPerson to item 1 of foundPeople
				my debugLog("CONTACTS: reading image property")
				set hasImage to (image of targetPerson) is not missing value
				my debugLog("CONTACTS: image present=" & hasImage)
				if hasImage then return true
			end if
		end tell
	on error errMsg number errNum
		my logLog("Contact image check error " & errNum & ": " & errMsg)
	end try
	return false
end contactAlreadyHasImage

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
			if (count of bits) ≥ 5 then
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

on addEmailIfMissing(targetPerson, emailToAdd)
	if emailToAdd is "" then return
	tell application "Contacts"
		set existingEmails to value of emails of targetPerson
		if existingEmails does not contain emailToAdd then
			make new email at end of emails of targetPerson with properties {label:"other", value:emailToAdd}
			save
			my logLog("Added alternate email to contact: " & emailToAdd)
		end if
	end tell
end addEmailIfMissing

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
