.PHONY: build install run test clean

VERSION ?= 0.1.0
BUILD_NUMBER ?= 1

build:
	swift build -c release
	VERSION="$(VERSION)" BUILD_NUMBER="$(BUILD_NUMBER)" ./scripts/package-app.sh

install: build
	sudo ditto build/VolumeMixer.app /Applications/VolumeMixer.app
	open /Applications/VolumeMixer.app

run: build
	open build/VolumeMixer.app

test:
	swift test

clean:
	swift package clean
