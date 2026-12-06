# Desk Mirrro — Free Open-Source Screen Mirroring

**Desk Mirrro** is an experimental, free, open-source screen-mirroring prototype for sharing a Mac screen with a nearby computer such as a Windows PC or Dell laptop. It uses WebRTC over your local network, without a cloud relay or a session timer.

> **Scope:** Desk Mirrro mirrors a selected Mac display into a receiver window. It does not create a separate extended desktop in macOS. If you need the Dell to appear as a real extended monitor, use a virtual-display solution such as [Osplay](https://github.com/akinalpfdn/osplay).

## Features

- Mac screen capture from the native macOS app
- Browser-based receiver for Windows, using current Edge or Chrome
- Direct WebRTC video between devices on the same local network
- Six-digit room pairing and no cloud media relay
- No subscription and no session time limit

## Requirements

- Mac running macOS 13 or later with Swift and Xcode Command Line Tools
- Windows PC with current Edge or Chrome
- Both computers on the same local network; 5 GHz Wi-Fi or Ethernet is recommended
- A network that allows local peer-to-peer WebRTC traffic

## Build the Mac app

1. Clone this repository on the Mac.
2. Run `./build-desktop.command`.
3. Open `Desk Mirrro.app` from the repository folder.
4. Allow local-network access when macOS asks.

## Connect a Windows receiver

1. Open Desk Mirrro on the Mac and copy the LAN URL shown under **Set up your Dell**.
2. Open that URL in Edge or Chrome on the Windows PC.
3. On the Windows receiver page, choose **Open receiver display** and note the six-digit code.
4. On the Mac app, choose **Mirror this screen**, enter the code, and select a display in the macOS screen-sharing picker.

The Windows side runs in a browser; it does not install a display driver. Because this project only mirrors into a window, it is not a replacement for extended-desktop products such as Osplay. The native Mac app is required for cross-device use; `start.command` is only a local browser preview.

## Performance and privacy

The video is sent directly between the two devices using WebRTC. No TURN server or cloud relay is configured. Router client isolation, guest Wi-Fi, firewalls, or VPN routing can prevent a direct connection. Use a wired connection or strong 5 GHz Wi-Fi for better smoothness. The app requests screen capture only after the user starts sharing and selects a display.

## Project status

This is a small prototype and has not been validated across every Mac, Windows, browser, or router combination. Contributions and bug reports are welcome. No performance or latency target is guaranteed.

## Search terms

Free screen mirroring · open-source screen sharing · Mac to Windows screen mirror · local-network display streaming · WebRTC screen sharing · Swift macOS screen capture · Desk Mirrro.

## License

MIT. See [LICENSE](LICENSE).
