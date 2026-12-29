These keep the key for Domo's encrypted files. macOS lets only the very
same program read it, so each version of Domo gets one of these, whatever it was
built with. They are made from `DomoKey/main.swift` and two files in
`Domo/Security`: `KeyKeeping.swift` and `MacSeal.swift`.

`scripts/build.sh key arm64` makes a new one. With that, Domo starts over with a new
key, and gets contacts and photos from the phone again.
