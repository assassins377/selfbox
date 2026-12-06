# platform

Small OS hooks that the rest of the client calls.

- `multicast_lock.dart` — Android `WifiManager.MulticastLock` for LAN discovery.
- `foreground.dart` — Android foreground service (`dataSync`) while a transfer runs, and while “screen off” is on.
- `desktop_channel.dart` / `desktop_shell.dart` — Linux tray menu and hide-on-close. The icon itself is created in `linux/runner/my_application.cc` with ayatana-appindicator.
- `desktop_autostart.dart` — XDG autostart file for the current executable.
- `background_policy.dart` — pure rules shared with tests.

mDNS and `ACCESS_LOCAL_NETWORK` are not wired here.
