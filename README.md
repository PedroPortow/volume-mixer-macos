# Volume Mixer

A native macOS menu-bar mixer for apps currently playing audio.

## Requirements

- Apple Silicon Mac
- macOS 14.2 or newer
- Xcode command-line tools

## Run

```sh
make run
```

Move an app's slider below 100%. macOS asks for System Audio Recording
permission the first time. The app returns to direct system playback at 100%.

## Notes

- The mixer follows the current default output device.
- Apps using another explicit output device aren't mixed.
- HDMI devices whose virtual format isn't 32-bit floating-point show an error
  instead of risking corrupted audio.
