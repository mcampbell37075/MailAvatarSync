-- Appended to the actual production source at test compilation time.
-- The fixture never opens Contacts or Mail or calls avatar providers.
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
		set fixtureIDs to {}
		set fixtureCompanyFlags to {}
		set fixtureEmailLists to {}
		if (count of argv) > 4 then
			repeat with rowText in items 5 thru -1 of argv
				set rowFields to my splitText(contents of rowText, "|")
				set addressList to {}
				if item 3 of rowFields is not "" then set addressList to my splitText(item 3 of rowFields, ",")
				set end of fixtureIDs to item 1 of rowFields
				set end of fixtureCompanyFlags to (item 2 of rowFields is "company")
				set end of fixtureEmailLists to addressList
			end repeat
		end if
		if operationName is "match-error" then set end of fixtureIDs to "unmatched-column"
		set selectionResult to my selectContactMatch(lookupAddress, originalAddress, domainText, {fixtureIDs, fixtureCompanyFlags, fixtureEmailLists})
		if item 2 of selectionResult then return "ambiguous"
		if item 1 of selectionResult is missing value then return "none"
		return item 1 of selectionResult
	end if
	if operationName is "snapshot-invalid" then
		set variantName to item 2 of argv
		if variantName is "flat" then set badSnapshot to {{"a"}, {true}, {"alerts@example.com"}}
		if variantName is "bad-flag" then set badSnapshot to {{"a"}, {"company"}, {{"alerts@example.com"}}}
		if variantName is "missing-id" then set badSnapshot to {{""}, {true}, {{"alerts@example.com"}}}
		if variantName is "column-count" then set badSnapshot to {{"a"}, {true}}
		return my selectContactMatch("new@example.com", "new@example.com", "example.com", badSnapshot)
	end if
	if operationName is "snapshot-missing-email" then
		set selectionResult to my selectContactMatch("new@example.com", "new@example.com", "example.com", {{"a", "b"}, {true, true}, {missing value, {"old@example.com"}}})
		return item 1 of selectionResult
	end if
	if operationName is "lock-acquire" then return my acquireLockAt(item 2 of argv, (item 3 of argv as integer), 0.01)
	if operationName is "lock-release" then
		my releaseContactLock(item 2 of argv)
		return "released"
	end if
	error "Unknown test operation: " & operationName
end run
