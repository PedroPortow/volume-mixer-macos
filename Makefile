.PHONY: build run test clean

build:
	swift build -c release
	./scripts/package-app.sh

run: build
	open build/VolumeMixer.app

test:
	swift test

clean:
	swift package clean

