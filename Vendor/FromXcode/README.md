What only Xcode's own tools can make: the packed icon and accent colour, and
what Shortcuts knows about Domo's actions. `scripts/build.sh` puts them into
the app.

After a change to `Domo/Assets.xcassets` or `Domo/Services/DomoIntents.swift`,
build the scheme with Xcode and take them from `Domo.app/Contents/Resources`.
