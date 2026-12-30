# UserStore: where this branch stands

*Written 2026-12-30.* The branch `user-store` adds `UserStore`: a store for the user's own data that they can
move between the browser, their Google Drive and their iCloud, in a dialog. It is complete as far as it can be
without accounts. **It has never talked to Google's or Apple's real servers**, as that needs IDs registered with them.

How to use it and how to get the IDs: "Keeping data in the user's account" in the [README](../../README.md).

## To pick it up

1. Bring the branch up to date with `main`, and run the tests.
2. Get a Google client ID and put it in `Examples/UIDemo/Services.swift`. This is the easier of the two. iCloud needs an Apple
   Developer account; without one, leave it out: each service works without the other.
3. `jynx host -b UIDemo`, press Storage, and go through the UserStore checks in [manual-tests.md](../manual-tests.md).
4. Settle, or accept, the two `UserStore` entries in [design-issues.md](../design-issues.md).
5. Merge. Habit is the likeliest app to use it first. Its present saves carry over, as the keys stay the same.

## What to check first with real accounts

These are what the stand-ins can't show:

- Google: that `drive.appdata` is granted, that `headRevisionId` changes with every save (it is how changes by another device are
  noticed), and that signing in again after an hour takes only a click or two.
- iCloud: that Apple's window sends its answer back, that a missing record gives `NOT_FOUND` and an outdated one `CONFLICT`, that the
  record type `JynxUserStore` with the String field `text` is enough, and that a record near 1 MB is accepted.
- Safari: that Apple's and Google's windows aren't blocked as pop-ups.

## Where things are

| File | What |
|---|---|
| `Sources/Jynx/UserStore.swift` | The store, moving, syncing, and merging (`UserDocument`) |
| `Sources/Jynx/Platform/GoogleDriveConnection.swift` | Google Identity Services and Drive's REST API |
| `Sources/Jynx/Platform/CloudKitConnection.swift` | Apple's CloudKit JS |
| `Sources/Jynx/Platform/WebServices.swift` | Requests, loading scripts, sessionStorage |
| `Sources/JynxUI/UserStoreDialog.swift` | The dialog |
| `Tests/JynxTests/UserStoreTests.swift` | Tests with made-up services, run natively |

`Persistent` changed too: it no longer writes a default that nobody has changed. Otherwise every new device would start with a
conflict between its defaults and the user's data.

## Decisions, and why

- **The device's copy is the one the app uses**, and the service has one JSON document with all keys. So apps stay
  synchronous and work offline.
- **Moving doesn't delete the old service's copy.** Other devices may still use it. The dialog offers to delete it.
- **Google's token isn't revoked on signing out**, as that would sign out the user's other devices too.
- **Tokens are only in sessionStorage**, so they are gone when the tab is closed.
- **CloudKit JS, not Apple's REST API directly**: what its servers really do differs from the documentation (the session comes as
  `ckSession`, not `ckWebAuthToken`).
- **CloudKit JS signs in only through its own button**, so there is a hidden one that is clicked by the program. The script disarms
  it after one click, for 14 minutes, and its `signOut()` doesn't bring it back. `CloudKitConnection` works around both.
- **Drive can't save only if a file is unchanged**, so for a moment between checking and saving, another device's change can be lost.

## Testing without accounts

The scripts here run UIDemo in headless Chrome, with stand-ins for the servers and for Google's script. Apple's script is
the real one, so they need a network connection. They need Python with `websockets`, and `google-chrome`.

1. Put made-up IDs in `Examples/UIDemo/Services.swift`, and don't commit them:
   `.google(clientID: "test.apps.googleusercontent.com")`, `.iCloud(container: "iCloud.test", apiToken: "abc", environment: .development)`.
2. `jynx web -b -c debug UIDemo`
3. `python3 docs/user-store/google.py`, `icloud.py` and `moving.py`. Each takes under a minute. They print what the servers were asked and hold, and
   save screenshots. They don't pass or fail by themselves: read the output. They click at fixed places, so a change to the layout of UIDemo or the dialog breaks them.

## Sources

- [Google: the token model](https://developers.google.com/identity/oauth2/web/guides/use-token-model)
- [Google: the app data folder](https://developers.google.com/workspace/drive/api/guides/appdata) and [scopes](https://developers.google.com/workspace/drive/api/guides/api-specific-auth)
- [Apple: CloudKit web services](https://developer.apple.com/library/archive/documentation/DataManagement/Conceptual/CloudKitWebServicesReference/SettingUpWebServices.html) (out of date in places)
- Apple forums on signing in: [764076](https://developer.apple.com/forums/thread/764076), [795097](https://developer.apple.com/forums/thread/795097)
- [CloudKit catalog](https://cdn.apple-cloudkit.com/cloudkit-catalog/), a working example by Apple
