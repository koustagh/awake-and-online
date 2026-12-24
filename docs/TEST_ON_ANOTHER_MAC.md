# Try it on macOS 15 or an Intel Mac

About 30 minutes. You build the app on your own Mac, so there's no file of mine to trust, no Apple account to use, and **no security setting to change**. If macOS blocks something, stop there and tell me. That is a result too.

So far only GitHub's virtual machines have run the app on these systems: it builds, passes its tests, starts, and recovers after a crash. Nobody has reported a real Mac yet.

## 1. Tools

`swift --version` should say 6.2 or later. The right version for each system:

| Your macOS | Apple's tools |
|---|---|
| 15.6 or later | Xcode 26.3 (tried on virtual machines) |
| 26.2 or later | Xcode 26.6 (tried on virtual machines) |
| 26.6 or later, Apple silicon | Xcode 27 or its Command Line Tools (what I develop with) |

On macOS 15 the Command Line Tools 26.3 without Xcode should be enough, but nobody has tried that yet. `xcode-select --install` or *System Settings › General › Software Update* installs them. Homebrew can't install the app on macOS 15 or on Intel yet.

## 2. Build and start

```sh
git clone --branch v1.2.0 --depth 1 https://github.com/koustagh/awake-and-online.git
cd awake-and-online
scripts/build-app.sh
lipo -archs build/AwakeAndOnline.app/Contents/MacOS/AwakeAndOnline
open build/AwakeAndOnline.app
```

`lipo` prints `x86_64` on Intel and `arm64` on Apple silicon. An icon appears in the menu bar. If the build fails, the first error message is all I need.

## 3. Try it

| Step | What should happen |
|---|---|
| Open the menu, the report and Settings | Nothing is cut off, empty or unreadable |
| Start a session with **Keep Awake**. In Terminal: `pmset -g assertions \| grep "Awake & Online"` | One line during the session, none after *Stop Session* |
| Switch on **Network Monitor** and download something large | The rate in the menu goes up and down with it |
| During a session choose *Apple menu › Sleep*, wait two minutes, wake the Mac | The report shows the sleep, with about the right length |
| On a MacBook, unplug the adapter during a session and plug it in again | Two events on the timeline |
| Stop the session and open **History** | The session is there, with its timeline |
| Quit and start the app again | History is still there, and no session starts by itself |

If you like: a whole night with the lid open, or Mouse Jiggler (it needs the Accessibility permission).

## 4. Tell me

[Open an issue with "I tested it"](https://github.com/koustagh/awake-and-online/issues/new?template=tested.yml): the Mac, the macOS version, the output of `swift --version`, and what differed. A plain "all of it worked" is just as useful. Please leave out addresses, server names and screenshots of private networks.

## 5. Remove it

Quit the app from its menu, then delete the `awake-and-online` folder. Settings and history stay until you remove them:

```sh
defaults delete online.awakeand.app
rm -r ~/Library/Application\ Support/online.awakeand.app
```

If you allowed Mouse Jiggler, also remove the app under *System Settings › Privacy & Security › Accessibility*.
