---
layout: page
title: Support
permalink: /support.html
---

# Support — Hey Reachy

Hey Reachy is an independent, open-source client for the Reachy Mini. Everything below is answered in public, so the
fastest route is usually an issue rather than an email.

## What you need

- **A Reachy Mini, or none at all.** The app is a pure network client for the robot's daemon: on a **Wireless** robot
  that daemon runs on the robot itself, and on a **Lite** one it runs on the computer the robot is plugged into —
  which is also where its Wi-Fi, its updates and its caches live, so those cards are not shown for it. With no robot,
  **Start the simulator**, under Developer on the Connect screen,
  starts one the app carries: the robot's own shape and movement, with no
  camera, no app store and no Wi-Fi behind it. There is still no account to create.
- **Daemon 1.9.0 or newer.** Newer 1.x daemons connect with a compatibility warning; older or different-major versions
  are refused before any command is sent.
- **iOS 18, macOS 15 or tvOS 26.** One free download from the
  [App Store](https://apps.apple.com/app/hey-reachy/id6799644194) covers iPhone, iPad, Mac and Apple TV.
  On Apple Vision Pro, the App Store offers the iPad app, which needs visionOS 2.
  A native app for it is not in the App Store yet.
  The Mac needs Apple M1 or later.
  The [public beta](https://testflight.apple.com/join/CGjefT9a) is on TestFlight.

## Getting help

- **[Open an issue](https://github.com/alexey1312/reachy-mini-swift/issues)** — the best place for a bug or a feature
  request. Include your daemon version (the Robot tab shows it), your device and OS, and what you expected instead.
- **TestFlight feedback** — take a screenshot inside the app, or use _Send Beta Feedback_ in TestFlight. Both reach the
  developer with the build and device details attached.
- **Email** — [akakoulin.dev@gmail.com](mailto:akakoulin.dev@gmail.com) for anything that does not belong in public.

## First-run snags

**The app cannot find the robot.** iOS asks for the Local Network permission the first time the app looks for a robot,
and discovery finds nothing until it is granted. If it was dismissed, turn it back on in Settings → Hey Reachy → Local
Network. Failing that, type the robot's address by hand in the field under the robot list on the Connect screen —
`reachy-mini.local` or its IP.

**A Lite robot or a simulated daemon is not reachable from a phone.** Both are the same daemon run on a computer, and
it binds that computer's loopback unless it was started with `--fastapi-host 0.0.0.0`. Same Wi-Fi or not, the
connection is refused by that computer before the daemon ever sees it.

**Bluetooth setup does not complete.** The Bluetooth provisioning path is written against the daemon's own
`bluetooth_service.py` and verified against stubs, but it has not yet run against real hardware — treat it as the least
proven part of the app, and please report what you see. The fallback is to join the robot's own hotspot and set Wi-Fi
up over that.

**Nothing loads after a network change.** Robots are identified by hardware id rather than by address, so the same
robot on a new IP is still the same robot; pull to refresh, or reconnect from the Connect screen.

**Files or Wi-Fi settings are missing on a remote session.**
A session through the Hugging Face relay carries commands, the camera and the 3D scene,
which it draws from the app's own copy of the robot.
The file browser and Wi-Fi setup have no route over the relay and stay on the local network.

## A note on your network

The robot's daemon provides no authentication and no encryption of its own. Use Hey Reachy on a trusted private network
or on the robot's own access point — never through a port forward or a public address. Reaching a robot from outside
its network goes through the Hugging Face relay, which brokers a WebRTC session between two peers authenticated with
the same account, so the daemon's port is still never exposed.

## Privacy

Nothing is collected — see the [privacy policy](privacy.html).

## Not affiliated with Pollen Robotics

Hey Reachy is unofficial. For questions about the robot itself, its firmware or its warranty, contact
[Pollen Robotics](https://www.pollen-robotics.com).
