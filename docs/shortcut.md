# The Glowfield Signal shortcut

iOS doesn't let apps read Wi-Fi signal strength, but the Shortcuts action **Get Network Details** can (iOS 17+). Glowfield comes with a signed shortcut that reads the values and hands them over, about once a second, without leaving the app.

## Set it up

In Glowfield, open Settings › Live Signal:

1. Tap **Add the Shortcut**, then **Add Shortcut**.
2. Turn on its automation.
   - **iOS 27:** the automation comes inside the shortcut, switched off. Tap **Edit**, tap the arrow next to **When Glowfield is Opened**, and turn on **Enabled**. iOS makes the person do this step; an app can't.
   - **iOS 17 to 26:** in Shortcuts, open Automation, add **App › Glowfield › Is Opened › Run Immediately**, and pick **Glowfield Signal**.
3. Go back to Glowfield. The same screen shows the reading once it arrives.

Any run starts the loop, so Back Tap or the Action Button works too. If you built the older **Glowfield Reading** shortcut by hand, delete it: the actions it used are gone.

## How it works

1. Opening Glowfield starts the shortcut in the background.
2. It reads each detail and passes them as "Key: value" lines to `SendWiFiSignalIntent`, which runs inside the app.
3. The intent answers at once with how many seconds to wait (`SignalBridge.pause`): one while a screen shows the signal or a test is waiting for a reading, three otherwise.
4. The shortcut waits that long and goes round again. No answer means stop, which happens when Glowfield leaves the screen or a newer run takes over.

The waiting has to happen in the shortcut. If the app holds the call open instead and someone closes it, iOS shows "Automation failed".

## Change it

`App/Resources/Shortcut/Glowfield Signal.shortcut` is made by a script, never by hand:

```
python3 scripts/make-shortcut.py "App/Resources/Shortcut/Glowfield Signal.shortcut"
```

- It needs a Mac signed in to iCloud, because Apple signs the file. The file holds action names, the bundle ID and the team ID, and nothing about who made it.
- The script opens the signed file and checks its steps before saving it. Signing two shortcuts at once once swapped them, and a test one with made-up numbers nearly shipped.
- The signing certificate in the current file **expires on 25 January 2028**. Make the file again before then.
- The shortcut names `SendWiFiSignalIntent` and its `details` and `run` parameters. Renaming any of them breaks the copies people have already added.
