# Volume Mixer

<p align="center">
  <img src="Resources/AppIcon.png" width="160" alt="Volume Mixer icon">
</p>

A lightweight, native macOS menu-bar mixer for controlling the volume of each
app currently playing audio.

## Requirements

- Apple Silicon Mac
- macOS 14.2 or newer
- Xcode command-line tools

## Install

Clone this repository, then build and install the app locally:

```sh
xcode-select --install
make install
```

This installs Volume Mixer in `/Applications` and launches it. macOS may ask
for your administrator password while copying the app. Because it is built
locally, no Apple Developer account or signing credentials are needed.

Open the menu-bar icon and lower an app's slider. The first time, macOS asks
for System Audio Recording permission. Volume Mixer processes audio in memory;
it does not save recordings or send data over the network.

If permission was denied, open **System Settings → Privacy & Security → Screen
& System Audio Recording**, enable Volume Mixer, and relaunch it.

## Run without installing

To build and run directly from the repository:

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

## Limitations

- The mixer follows the current default output device.
- Apps using another explicit output device aren't mixed.
- HDMI devices whose virtual format isn't 32-bit floating-point show an error
  instead of risking corrupted audio.
- Setting an app to 100% removes its custom audio route.

## Uninstall

Quit Volume Mixer and move `/Applications/VolumeMixer.app` to the Trash. Its
optional permission can then be removed in System Settings.

## License

[MIT](LICENSE)
