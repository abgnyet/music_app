# Music for iPhone (native shell)

A small iPhone app that shows the same Music page, but plays sound with iOS's own player,
so songs keep playing and move to the next one when the screen is locked.
Lock-screen buttons and now-playing info work. Updates to the page still come from the server.

NOT built or tested yet: this project was written on Windows, and a Mac is needed to build it.

## How to build and install
1. Open the Actions tab > "Build iPhone app (unsigned .ipa)" > Run workflow.
2. Download `Music-ipa` from the finished run and unzip it to get `Music.ipa`.
3. Install it with Sideloadly or SideStore using your own Apple ID. A free Apple ID's apps expire after 7 days and need re-signing.
4. Open the app, type your server address once (hold two fingers on the screen to change it later), sign in, play some songs, lock the screen.

## Start music from Shortcuts (for example when the car connects)
The app adds a "Play Music" action to Shortcuts. It opens the app and carries on with the last song or queue, or plays Made for you if nothing is queued.
1. Shortcuts > Automation > + > pick "CarPlay" (Connects) or "Bluetooth" (your car, Is Connected).
2. Choose "Run Immediately" and turn off "Notify When Run".
3. Add the action: search "Music" and pick "Play Music".
Fallback: the link musicapp://play does the same (Shortcuts action "Open URLs").
Needs iOS 16 or newer.

If the build fails, send the last lines of the log and it can be fixed.

## App ID (bundle ID)

The bundle ID in `ios/project.yml` is `io.citrine3903.ximenia5816`, the app ID of the FlareStore shared signing profile. It must match that profile, or tapping the player on the lock screen or Dynamic Island will not open the app. Hold two fingers on the app screen to see both: "App ID" and "Profile" (after the team prefix) should be the same. If FlareStore's certificate changes, update the bundle ID to the new profile's app ID and rebuild.
