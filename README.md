# MouseDetector

A small macOS menu bar utility that switches **Natural scrolling** based on which pointing devices are connected.

| Connected devices | Natural scrolling |
| --- | --- |
| Mouse connected | Off |
| Trackpad only | On |
| Neither detected | Left unchanged |

A mouse takes priority: if a mouse and a trackpad are both connected, natural scrolling stays off.

## Install

Download `MouseDetector-1.0.0.zip` from the [latest release](https://github.com/thomasbyrdal/MouseDetector/releases/latest), unzip it, and move `MouseDetector.app` to `/Applications`.

The app is ad-hoc signed, so the first launch may be blocked by Gatekeeper:

1. Right-click `MouseDetector.app` and choose **Open**.
2. Confirm **Open**.

You can also allow it in **System Settings → Privacy & Security**.

The mouse icon in the menu bar shows the current state. Use **Launch at Login** if you want it to keep running after a restart.

## Build from source

Requires macOS 13 or later and the Xcode Command Line Tools.

```bash
./build.sh
open .build/MouseDetector.app
```

Print the current detection without changing anything:

```bash
.build/MouseDetector.app/Contents/MacOS/MouseDetector --print-status
```

## Notes

- Detection reads connected HID devices and does not need Input Monitoring.
- The live scroll switch uses the same system function as System Settings. That function is private, so a future macOS release could require a logout before the change applies.
- Universal Control’s virtual mouse is ignored, so it does not count as a connected mouse.
- Some wireless keyboard/mouse receivers advertise themselves as a mouse even when only a keyboard is paired.
