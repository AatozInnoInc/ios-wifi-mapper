# The companion Shortcut

iOS doesn't let apps read Wi-Fi signal strength, but the Shortcuts action **Get Network Details** can (iOS 17+). The companion Shortcut reads the values and passes them to WiFi Mapper's **Log Wi-Fi Reading** action.

## Build it

1. In Shortcuts, create a new Shortcut named **WiFi Mapper Reading**. The name must match Settings › Shortcut name in the app.
2. Add **Get Network Details** set to *Wi-Fi* / *RSSI*.
3. Add one more Get Network Details action per field:
   - Noise
   - Channel Number
   - TX Rate
   - RX Rate
   - Wi-Fi Standard
   - BSSID
   - Network Name
4. Add **Log Wi-Fi Reading** (from WiFi Mapper) and set each parameter to the matching Get Network Details result. Only RSSI is required.

There's also **Log Wi-Fi Details (Text)**, which takes one text block. You can feed it a Dictionary built from the details, or "Key: value" lines, and the app parses it (`ShortcutPayload` in Core).

## Trigger it

- **Automatically:** Settings › Signal source › *Run Shortcut automatically*. The app opens the Shortcut for each test point and comes straight back.
- **Hands-free:**
  1. Settings › Accessibility › Touch › Back Tap › Double Tap › **WiFi Mapper Reading**, or assign it to the Action Button.
  2. In the app, choose Settings › Signal source › *Back Tap / Action Button*.
  3. Double-tap the back of the phone while a test runs.

## Publish it

Once it works:

1. Use Share › Copy iCloud Link on the Shortcut.
2. Set that URL as `ShortcutRunner.installURL` in `App/Services/Signal/ShortcutRunner.swift`.

The setup screen then shows an **Add the WiFi Mapper Shortcut** button.
