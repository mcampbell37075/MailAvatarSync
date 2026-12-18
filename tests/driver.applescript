-- Appended to the actual production source at test compilation time.
-- The fixture never opens Contacts or Mail or calls avatar providers.
script fixtureContacts
	property contactRows : {}
	property failExact : false
	on exactMatches(addressText)
		if failExact then error "simulated Contacts query failure"
		set matchesList to {}
		repeat with cardRow in contactRows
			set cardData to contents of cardRow
			if item 3 of cardData contains addressText then set end of matchesList to cardData
		end repeat
		return matchesList
	end exactMatches
	on companyMatches()
		set matchesList to {}
		repeat with cardRow in contactRows
			set cardData to contents of cardRow
			if item 2 of cardData then set end of matchesList to cardData
		end repeat
		return matchesList
	end companyMatches
	on contactIdentifier(cardData)
		return item 1 of cardData
	end contactIdentifier
	on contactAddresses(cardData)
		return item 3 of cardData
	end contactAddresses
end script

on run argv
	set enableLogging to false
	set enableVerboseLogging to false
	set operationName to item 1 of argv
	if operationName is "email" then return my extractEmail(item 2 of argv)
	if operationName is "name" then return my extractName(item 2 of argv)
	if operationName is "domain" then return my extractDomain(item 2 of argv)
	if operationName is "company-domain" then return my companyMatchDomain(item 2 of argv)
	if operationName is "normalize" then return my normalizeHideMyEmail(item 2 of argv)
	if operationName is "relay" then return my resolvePrivateRelay(item 2 of argv, item 3 of argv)
	if operationName is "identity" then
		set isRelay to (item 4 of argv is "true")
		return my joinItems(my contactLookupIdentity(item 2 of argv, item 3 of argv, isRelay), "|")
	end if
	if operationName is "aliases" then
		set savedAddresses to {}
		if (count of argv) > 3 then set savedAddresses to items 4 thru -1 of argv
		return my joinItems(my missingContactEmails(savedAddresses, item 2 of argv, item 3 of argv), "|")
	end if
	if operationName is "match" or operationName is "match-error" then
		set lookupAddress to item 2 of argv
		set originalAddress to item 3 of argv
		set domainText to item 4 of argv
		set fixtureRows to {}
		if (count of argv) > 4 then
			repeat with rowText in items 5 thru -1 of argv
				set rowFields to my splitText(contents of rowText, "|")
				set addressList to {}
				if item 3 of rowFields is not "" then set addressList to my splitText(item 3 of rowFields, ",")
				set end of fixtureRows to {item 1 of rowFields, (item 2 of rowFields is "company"), addressList}
			end repeat
		end if
		set contactRows of fixtureContacts to fixtureRows
		set failExact of fixtureContacts to (operationName is "match-error")
		set selectionResult to my selectContactMatch(lookupAddress, originalAddress, domainText, fixtureContacts)
		if item 2 of selectionResult then return "ambiguous"
		if item 1 of selectionResult is missing value then return "none"
		return item 1 of (item 1 of selectionResult)
	end if
	if operationName is "lock-acquire" then return my acquireLockAt(item 2 of argv, (item 3 of argv as integer), 0.01)
	if operationName is "lock-release" then
		my releaseContactLock(item 2 of argv)
		return "released"
	end if
	error "Unknown test operation: " & operationName
end run
