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

If the build fails, send the last lines of the log and it can be fixed.
