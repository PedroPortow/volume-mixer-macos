.PHONY: build run test release clean

VERSION ?= 0.1.0
BUILD_NUMBER ?= 1

build:
	swift build -c release
	VERSION="$(VERSION)" BUILD_NUMBER="$(BUILD_NUMBER)" ./scripts/package-app.sh

run: build
	open build/VolumeMixer.app

test:
	swift test

release:
	VERSION="$(VERSION)" BUILD_NUMBER="$(BUILD_NUMBER)" CODESIGN_IDENTITY="$(CODESIGN_IDENTITY)" NOTARY_PROFILE="$(NOTARY_PROFILE)" ./scripts/release-app.sh

clean:
	swift package clean
