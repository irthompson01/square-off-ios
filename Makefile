# Square Off iOS: common commands.
#   make phone             build, install and launch on the connected iPhone
#   make phone DEVICE=<udid> TEAM=<team id>   another device or team
#   make devices           list connected devices (find the UDID)
#   make generate | build | test
#   make archive | export | testflight        Release archive, .ipa, upload to App Store Connect
#   make bump [VERSION=x.y.z] [BUILD=n]       version/build in project.yml (build +1 by default)
#   make release-check                        archive and verify plist, entitlements, icon, privacy manifest
#   make screenshots                          App Store screenshot sets from the simulators (scripts/store-screenshots.sh)
#   make phone-admin | build-admin | test-admin   the admin console app (never submitted)
#
# Store listing text, review notes and the submission checklist live in docs/app-store/.

DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer
export DEVELOPER_DIR

PROJECT   := SquareOff.xcodeproj
SCHEME    ?= SquareOff
APP_NAME  ?= SquareOff
BUNDLE_ID ?= com.novastrada.squareoff
# iPhone 14 "HODOR14" and the Apple Development team in Xcode.
DEVICE    ?= 00008110-001A026A3E39401E
TEAM      ?= 5M999SV4VM
SIMULATOR ?= iPhone 17

DEVICE_APP := build-device/Build/Products/Debug-iphoneos/$(APP_NAME).app

ARCHIVE     := build-archive/SquareOff.xcarchive
ARCHIVE_APP := $(ARCHIVE)/Products/Applications/SquareOff.app
EXPORT_DIR  := build-archive/export
IPA         := $(EXPORT_DIR)/SquareOff.ipa
ICON        := SquareOff/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png
# App Store Connect API key (Users and Access › Integrations, App Manager role): the .p8 lives in
# keys/AuthKey_$(ASC_KEY_ID).p8 (gitignored) or ~/.appstoreconnect/private_keys/.
ASC_KEY_ID    ?=
ASC_ISSUER_ID ?=
API_PRIVATE_KEYS_DIR ?= $(CURDIR)/keys
export API_PRIVATE_KEYS_DIR

.PHONY: phone phone-build phone-install phone-launch devices generate build test \
	archive export export-check testflight bump release-check screenshots phone-admin build-admin test-admin

screenshots:
	scripts/store-screenshots.sh

# The admin console: same recipes, other scheme, bundle id and product name.
phone-admin:
	$(MAKE) phone SCHEME=SquareOffAdmin APP_NAME=SquareOffAdmin BUNDLE_ID=com.novastrada.squareoff.admin
build-admin:
	$(MAKE) build SCHEME=SquareOffAdmin
test-admin:
	$(MAKE) test SCHEME=SquareOffAdmin

phone: phone-build phone-install phone-launch

phone-build: generate
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Debug \
		-destination 'id=$(DEVICE)' -derivedDataPath build-device \
		-allowProvisioningUpdates DEVELOPMENT_TEAM=$(TEAM) build -quiet

phone-install:
	xcrun devicectl device install app --device $(DEVICE) $(DEVICE_APP)

# Launching needs the phone unlocked; the app is installed either way.
phone-launch:
	@xcrun devicectl device process launch --device $(DEVICE) $(BUNDLE_ID) >/dev/null 2>&1 \
		&& echo "Launched $(APP_NAME) on $(DEVICE)." \
		|| echo "Installed. Unlock the phone and open $(APP_NAME) (it can't launch while the phone is locked)."

devices:
	xcrun devicectl list devices

generate:
	xcodegen generate --quiet

build: generate
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) \
		-destination 'platform=iOS Simulator,name=$(SIMULATOR)' -derivedDataPath build build -quiet

test: generate
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) \
		-destination 'platform=iOS Simulator,name=$(SIMULATOR)' -derivedDataPath build test -quiet

# --- Release -----------------------------------------------------------------------------

archive: generate
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Release \
		-destination 'generic/platform=iOS' -archivePath $(ARCHIVE) \
		-allowProvisioningUpdates DEVELOPMENT_TEAM=$(TEAM) archive -quiet

export: archive
	xcodebuild -exportArchive -archivePath $(ARCHIVE) -exportPath $(EXPORT_DIR) \
		-exportOptionsPlist ExportOptions.plist -quiet

# The archive is signed for development (automatic signing); the export re-signs it with the
# "Square Off App Store" profile. This checks the build that would be uploaded, and uploads nothing.
export-check: export
	@mkdir -p $(EXPORT_DIR)/check && unzip -oq $(IPA) -d $(EXPORT_DIR)/check
	@echo "--- exported build"; ENT=$$(codesign -d --entitlements :- $(EXPORT_DIR)/check/Payload/$(APP_NAME).app 2>/dev/null | tr -d '\n\t '); \
	  echo "$$ENT" | grep -q 'aps-environment</key><string>production' || { echo "FAIL: the exported build is not signed for production push (regenerate and install the \"Square Off App Store\" profile)"; exit 1; }; \
	  if echo "$$ENT" | grep -q 'get-task-allow</key><true/>'; then echo "FAIL: the exported build is debuggable (get-task-allow)"; exit 1; fi; \
	  echo "aps-environment: production, not debuggable"

# Run `make bump` before every upload (App Store Connect rejects a reused build number) and tag it
# `v<version>-b<build>`. If a future Xcode drops altool, switch ExportOptions.plist `destination`
# to `upload` and pass `-authenticationKeyPath/-authenticationKeyID/-authenticationKeyIssuerID`
# to `xcodebuild -exportArchive` instead.
testflight: export-check
	@test -n "$(ASC_KEY_ID)" -a -n "$(ASC_ISSUER_ID)" || \
		{ echo "Set ASC_KEY_ID and ASC_ISSUER_ID (key file: keys/AuthKey_<id>.p8)"; exit 1; }
	xcrun altool --upload-app -t ios -f $(IPA) --apiKey $(ASC_KEY_ID) --apiIssuer $(ASC_ISSUER_ID)

# agvtool is useless with a generated project: project.yml is the only durable place for versions.
bump:
	@cur=$$(sed -nE 's/^ *CURRENT_PROJECT_VERSION: "([0-9]+)"/\1/p' project.yml | head -1); next=$${BUILD:-$$((cur + 1))}; \
	sed -i '' -E "s/^( *CURRENT_PROJECT_VERSION: \")[0-9]+/\1$$next/" project.yml; \
	if [ -n "$(VERSION)" ]; then sed -i '' -E 's/^( *MARKETING_VERSION: ")[^"]+/\1$(VERSION)/' project.yml; fi; \
	xcodegen generate --quiet; grep -E 'MARKETING_VERSION|CURRENT_PROJECT_VERSION' project.yml

release-check: archive
	@echo "--- Info.plist"; plutil -p $(ARCHIVE_APP)/Info.plist | grep -E 'Version|NonExempt|Category|BundleIdentifier'
	@echo "--- entitlements"; codesign -d --entitlements :- $(ARCHIVE_APP) 2>/dev/null | grep -E 'associated-domains|applesignin|square-off' || echo "MISSING entitlements"
	@echo "--- entitlements sanity"; ENT=$$(codesign -d --entitlements :- $(ARCHIVE_APP) 2>/dev/null); \
	  if echo "$$ENT" | grep -q 'mode=developer'; then echo "FAIL: Debug entitlements (mode=developer) in a Release archive"; exit 1; fi; \
	  WWW=$$(echo "$$ENT" | grep -o 'www.square-off.com' | wc -l | tr -d ' '); test "$$WWW" = 2 && echo "www.square-off.com applinks + webcredentials present" || { echo "FAIL: expected 2 www.square-off.com entries, got $$WWW"; exit 1; }
	@echo "--- push"; ENT=$$(codesign -d --entitlements :- $(ARCHIVE_APP) 2>/dev/null); \
	  echo "$$ENT" | grep -q 'aps-environment' || { echo "FAIL: no aps-environment in the archive (turn on Push Notifications for the App ID)"; exit 1; }; \
	  grep -A1 'aps-environment' SquareOff/SquareOff.entitlements | grep -q 'production' || { echo "FAIL: SquareOff.entitlements does not ask for production push"; exit 1; }; \
	  echo "aps-environment present. The archive is signed for development; the export re-signs it for production (make export-check)."
	@echo "--- icon alpha (expect: no)"; sips -g hasAlpha $(ICON) | tail -1
	@echo "--- privacy manifest"; test -f $(ARCHIVE_APP)/PrivacyInfo.xcprivacy && echo "PrivacyInfo.xcprivacy present" || echo "MISSING PrivacyInfo.xcprivacy"
