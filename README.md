# Volume Mixer

<p align="center">
  <img src="Resources/AppIcon.png" width="160" alt="Volume Mixer icon">
</p>

A lightweight, native macOS menu-bar mixer for controlling the volume of each
app currently playing audio.

## Requirements

- Apple Silicon Mac
- macOS 14.2 or newer

## Install

Download `VolumeMixer-<version>.zip` from the repository's Releases page,
unzip it, and move **Volume Mixer.app** to `/Applications`.

Open the menu-bar icon and lower an app's slider. The first time, macOS asks
for System Audio Recording permission. Volume Mixer processes audio in memory;
it does not save recordings or send data over the network.

If permission was denied, open **System Settings → Privacy & Security → Screen
& System Audio Recording**, enable Volume Mixer, and relaunch it.

## Build from source

Install Xcode command-line tools, then run:

```sh
make run
```

The packaged app is created at `build/VolumeMixer.app`.

## Development

```sh
make test
make build
```

The integration test uses the Mac's real audio output and is skipped on CI.

## Release

Public builds must use a Developer ID Application certificate and Apple
notarization. Store notarization credentials once:

```sh
xcrun notarytool store-credentials VolumeMixer
```

Then create a signed, notarized ZIP:

```sh
make release \
  VERSION=0.1.0 \
  BUILD_NUMBER=1 \
  CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
  NOTARY_PROFILE=VolumeMixer
```

The release archive is written to `build/VolumeMixer-<version>.zip`.

## Limitations

- The mixer follows the current default output device.
- Apps using another explicit output device aren't mixed.
- HDMI devices whose virtual format isn't 32-bit floating-point show an error
  instead of risking corrupted audio.
- Setting an app to 100% removes its custom audio route.

## Uninstall

Quit Volume Mixer and move it from `/Applications` to the Trash. Its optional
permission can then be removed in System Settings.

## License

[MIT](LICENSE)
