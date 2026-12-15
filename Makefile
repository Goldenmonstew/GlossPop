PROJECT = GlossPop.xcodeproj
SCHEME  = GlossPop
DEST   ?= platform=macOS,arch=$(shell uname -m)

# Debug signing: a Developer ID identity (auto-detected from the keychain) keeps the binary's
# code-signing identity stable across rebuilds, so the Accessibility (TCC) grant sticks instead
# of re-prompting after every build. With no such certificate, builds fall back to unsigned
# ad-hoc exactly as before. Override: make build SIGN_ID="…" (or SIGN_ID= to force unsigned).
SIGN_ID ?= $(shell security find-identity -v -p codesigning 2>/dev/null \
	  | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)
ifeq ($(strip $(SIGN_ID)),)
SIGNING = CODE_SIGNING_ALLOWED=NO
else
SIGNING = CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$(SIGN_ID)"
endif

.PHONY: gen build test run clean llama-server

gen:
	xcodegen generate

build: gen
	xcodebuild build -project $(PROJECT) -scheme $(SCHEME) \
	  -destination '$(DEST)' -configuration Debug \
	  -derivedDataPath build $(SIGNING) -quiet

# Tests use a dedicated Test configuration and bundle identity. The host stays unsigned so a
# hardened-runtime Developer ID build cannot block XCTest bundle injection (library validation),
# and the test host cannot inherit production TCC, Keychain or login-item identity.
test: gen
	xcodebuild test -project $(PROJECT) -scheme $(SCHEME) \
	  -destination '$(DEST)' -configuration Test -derivedDataPath build-test \
	  CODE_SIGNING_ALLOWED=NO -quiet

run: build
	open build/Build/Products/Debug/GlossPop.app

# Builds the pinned llama-server that `make build` bundles for the local engine (needs cmake).
llama-server:
	scripts/build-llama-server.sh

clean:
	rm -rf build build-test $(PROJECT)
