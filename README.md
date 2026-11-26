<p align="center"><img src="Icons/logo.png" alt="Casiopea" width="480"></p>

# Casiopea

Casiopea is an Apple TV app for watching streaming websites — the sites that collect movies and shows from many sources — with the Siri Remote, the way you'd use a native tvOS app. Instead of dragging a cursor around, a highlight moves between tiles, buttons and menus, the page scrolls to follow it, and videos are controlled from the remote.

Under the hood it is a full web browser for tvOS (WKWebView, tabs, search), built on private APIs that Apple does not allow in App Store apps. You build and install it yourself from this repository.

## Highlights

- **Focus navigation** on any website: swipe or press the arrows to move between links, buttons and tiles; rows and lists scroll with you and remember where you were.
- **Platforms** — your saved streaming sites as tiles, shown when the app starts.
- **Video players on the page**: focus goes into the site's player (even when it lives in an iframe from another site), Left/Right skip ±10 s while a video plays, Play/Pause works from anywhere.
- **Built-in full screen player** for direct video links, with fast-forward, scrubbing, subtitles and resume.
- **Casiopea Remote**: a web panel for your iPhone or Mac to type, use a trackpad, manage tabs and Platforms, and control playback.
- Sign-ins are kept between launches; tabs, several search engines, accent themes, privacy options.

## Using the remote

| Button | What it does |
|---|---|
| Swipe / arrows | Move the highlight. Up past the top of the page reaches the toolbar. |
| Left / Right while a video plays | Skip back / forward 10 s (unless one of the player's menus is open). |
| Press (Select) | Open the highlighted item. On a video player, it steps inside the player. |
| Hold Select | Context menu: open the link in a new tab, add the page to Platforms, use the cursor (now, or always on this site). |
| Back | Close the page's pop-up or the player's menu, step out of the player, otherwise go back. At the start of history, press it again to exit. |
| Back twice, quickly | Settings. |
| Play/Pause | Play or pause the page's video; with no video, the Quick Menu (address & search, reload, forward, site home). |
| Play/Pause twice | Settings. |

**Cursor mode** is there for pages focus navigation can't handle (pick it from the context menu; it also turns on by itself on pages with nothing to highlight): move with the touch surface, press to click, the arrows scroll, and double-pressing an arrow opens Tabs / Platforms / History / New Tab. Back returns to focus navigation.

## Platforms

- Casiopea opens on the Platforms grid; Back closes it and continues your last session. *Settings → Privacy → On Launch* switches between Platforms, Last Session and Home Page.
- Add the current site from the context menu (hold Select), from *Settings → Platforms*, or from Casiopea Remote. Each site is kept once.
- On the grid: press to open a platform, Play/Pause to open it in a new tab.
- *Platforms as Home Page* (Settings → Navigation) shows the grid for the home button and new tabs too.

## Video

- Videos play on the page. The site's full screen button, or a double press on a video in cursor mode, opens it full screen; a direct media link opens in the built-in player.
- Built-in player: Right fast-forwards 2× → 32×, Left slows down, Play/Pause resumes there; while paused Left/Right skip ±10 s; swipe to scrub; Down cycles subtitles; Back cancels a fast-forward or scrub. Videos resume where you left off.

## Casiopea Remote

While Casiopea is open, any browser on your network can open `http://<your-apple-tv>.local:8080` (*Settings → Casiopea Remote* shows the exact address). On iPhone, Share → Add to Home Screen gives it an app icon.

- Type a URL or search and open it on the TV (current or new tab); fill the text field the TV is asking for.
- Trackpad for the cursor (Capture mouse on a Mac; drag, tap and two-finger scroll on iPhone).
- Now playing: play/pause, −30/−10/+10/+30 s, seek bar, exit full screen.
- Tabs, Platforms (add, edit, reorder, delete) and what to open on launch.
- Send pages from other devices: a Shortcuts action that POSTs `{"text": <URL>, "newTab": true}` as JSON to `http://<your-apple-tv>.local:8080/api/open`, or the bookmarklet
  `javascript:window.open('http://<your-apple-tv>.local:8080/?tab=new&open='+encodeURIComponent(location.href))`.

It works only while Casiopea is in the foreground, and anyone on your Wi-Fi can use it — turn it off in Settings if you don't want that.

## Install

There is no ready-made build. Install Xcode, connect your Apple TV to your Mac (Xcode → Window → Devices and Simulators; Apple TV: Settings → Remotes and Devices → Remote App and Devices), open `_Project/Browser.xcodeproj`, choose your Apple TV as the destination and run the `Browser` scheme. Free Apple developer accounts need to reinstall the app every 7 days.

## Development

- How focus navigation works and what comes next (pop-up and ad blocking, handing streams to the native player, per-site configs written with AI): [`docs/specs/2026-11-26-focus-navigation-design.md`](docs/specs/2026-11-26-focus-navigation-design.md).
- Focus engine: `_Project/Browser/FocusEngine/focus-engine.js`, injected into every page and frame; `BrowserFocusNavigator` is its native bridge.
- Tests (no Apple TV needed): `_Project/Tests/run-focus-tests.sh` (Node) and `_Project/Tests/run-remote-tests.sh` (Casiopea Remote).
- App icon, Top Shelf and the Remote panel logo are generated from `Icons/logo.png` — see `Icons/README-icons.txt`.

## Credits

Casiopea is based on the open-source *tvOS Browser* by Steven Troughton-Smith and Jip van Akker, and is developed with the help of [Claude Code](https://claude.com/claude-code).

If you enjoy it, you can support development on [Ko-fi](https://ko-fi.com/T1G020UH4L).

This code is provided as is, with no warranty or liability. Use it at your own risk, and do **not** distribute builds of it on the App Store.
