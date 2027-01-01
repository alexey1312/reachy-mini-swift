---
layout: page
title: Privacy Policy
permalink: /privacy.html
---

# Privacy Policy — Hey Reachy

Last updated: 1 January 2027.

**The developer of Hey Reachy collects nothing.**
There is no server behind this app, no account with the developer, no analytics, no
crash reporting SDK and no advertising. Nothing you do in the app is sent anywhere the app does not need to reach to
do its job.
One optional feature, Generate, sends what you type to a Space that Pollen Robotics runs, and it asks you first (below).
From version 0.9.0, a second optional feature, web apps, gives a page that somebody else publishes your Hugging Face name,
and it asks you first too (below).

## What the app talks to

**Your robot.** The app is a client for the daemon that runs on the Reachy Mini Wireless itself. Commands, the state
stream, camera and audio, the recorded moves, the file browser — all of it goes directly between your device and your
robot over your own network. None of it passes through the developer.
With each request the app tells the robot its own name, its version and the operating system it runs on
(the `X-Reachy-Client` header over HTTP, and the `client_hello` message over a remote connection),
and nothing about you.

**Pollen Robotics, through the robot and not through the app.**
From software version 1.13.0 the robot itself sends Pollen Robotics a few anonymous usage events:
that it started, a daily heartbeat, which robot apps start, stop, install and update,
and which kinds of client connect to it, this app among them.
From version 1.14.0 they also say how long the robot was in use,
which JavaScript apps ran, and which moves from Pollen's own libraries played.
This app is named in them as `hey_reachy`.
Pollen says that these events never include IP addresses, robot names,
your Hugging Face identity, hardware ids, logs, camera or audio.
The robot sends them, not the app, and the switch **Share anonymous usage data** in Settings turns them off.
See [Pollen's telemetry documentation](https://huggingface.co/docs/reachy_mini/SDK/telemetry).

**Hugging Face, only if you sign in.**
Signing in is optional and drives four features:
installing robot apps from Hugging Face Spaces,
listing robots your account has linked,
reaching a robot outside its network through the Hugging Face relay,
and generating a personality (below).
The session is between your device and huggingface.co under your own account;
the token is stored
in the system Keychain on your device and can be removed by signing out. See
[Hugging Face's privacy policy](https://huggingface.co/privacy) for what they do with it.

**The conversation app on the robot.**
The conversation app is a robot app that runs on the robot, not in this app.
From its version 1.2.0 it can remember short facts about the people it talks to,
and it keeps them in its own folder on the robot.
This app shows those facts in the conversation settings, and can ask the robot to forget one or all of them.
It keeps no copy of them.
The same settings switch the memory off,
and switch off the conversation's use of the robot's camera.
The personalities you write are saved on the robot, in the conversation app's folder.
A new personality you close without saving stays on this device until you save it or start again.

From version 0.9.0, you can choose what the conversation app can use in a conversation,
and you can add sources for it: a Hugging Face Space, or your own server, for example Home Assistant.
The robot connects to these sources itself and sends them what a request needs.
This app does not connect to them.
If your server needs a token, this app sends the token to the robot once and does not save it on your device.
The conversation app keeps the token in its own folder on the robot, and deletes it when you remove the server.

**Pollen's personality Space, only when you generate a personality.**
In the personality editor, Generate sends the idea you type and the names of the robot's voices
to [Reachy Sticker Generator](https://huggingface.co/spaces/pollen-robotics/reachy-sticker-generator),
a public Hugging Face Space that Pollen Robotics runs.
The Space gives them to fal.ai, and an AI model from Google or OpenAI writes the personality.
The Space then draws an avatar with fal.ai from a few words about how the character looks, which that model wrote.
The Space puts each avatar and those words in a public gallery on Hugging Face, and publishes the gallery every five minutes.
When the avatar is on your device, the app asks the Space to remove it from the gallery.
A copy that the gallery published before that stays in the gallery's history on Hugging Face.
The app sends the Space no Hugging Face token and no cookie.
Like any website, the Space sees your device's IP address, and it uses that address to limit how often one device can ask.
Generate needs a Hugging Face sign-in, and it asks you to agree before its first use.
The avatar is kept on this device beside the personality, and the robot does not get it.

**Web apps, only when you open one.**
From version 0.9.0, the Apps tab can open web apps.
A web app is a web page that its author publishes as a Hugging Face Space.
The author is not the developer of this app.
The page opens on your device, and it controls your robot through the Hugging Face relay that Pollen Robotics runs.
The list of web apps comes from Pollen Robotics.
The app reads it without your account, and that server sees your device's IP address, like any website.

Before the list shows any app, a notice says what a web app receives, and you agree to it.
Before you open an app for the first time, its page in Hey Reachy lists what that app gets, and you choose to open it.
The app gets:

- A Hugging Face sign-in for web apps only.
  It gives your user name and your public profile, such as your display name and your picture.
  It cannot read your private repositories, and it cannot change your account.
  The app asks for it in your browser, keeps it in memory, and never stores it.
  A web app never gets the sign-in that this app uses for itself.
- The identifiers of your robot on the relay, so that the page can find it.
- The robot's motors, camera, microphone and speaker, while the web app is open.
- The microphone of your device, only if you allow it when the page asks.
  The page never gets the camera of your device.

What the page does with this data is the responsibility of its author, and this policy does not cover it.
The app opens a link that leaves the page in your browser.
When you close the web app, the app deletes everything that the page stored on your device.
You can report a web app to Hugging Face, and you can hide all apps of an author, from the app's page or its menu.

**Apple, for the platform features you use.** TestFlight feedback and crash reports go to Apple and are governed by
Apple's own terms. The app itself sends nothing to Apple beyond what any app does.

**The robot check report, only if you share it.**
From version 0.9.0, the app can check the motors, the camera, the microphones and the speaker of your robot,
and write a report about them.
The app shows you the full report first, and it sends the report nowhere by itself.
You choose if you copy it or share it, and with whom.
The report holds the results of the check, the versions of the app and of the robot's software,
the kind of robot, its health values and the recent connection events.
It leaves out the robot's name, network addresses, the serial number, the Wi-Fi name,
your Hugging Face name and every token.
The report holds no picture and no sound.

## What stays on your device

Robot addresses and identities, your preferences, the Hugging Face token (in the Keychain) and any files you download
from the robot.
The list of authors you hid is kept here too, and from version 0.9.0 the list of web apps you agreed to open.
The avatars of the personalities you generated are kept here too, and deleting a personality removes its avatar.
Deleting the app removes them.

## Permissions

| Permission        | Why                                                                                                                                  |
| ----------------- | ------------------------------------------------------------------------------------------------------------------------------------ |
| **Local Network** | To find your robot over Bonjour and reach its daemon. The app scans for robots, not for anything else.                               |
| **Bluetooth**     | Only to put a new robot onto Wi-Fi, and only from that setup flow.                                                                   |
| **Microphone**    | To speak through the robot's speaker during a live session. From version 0.9.0, also in a web app that asks for it, if you allow it. |
| **Camera**        | Never used to record. The permission string is declared because the WebRTC stack that receives the robot's video references the API. |

## Children

The app is not directed at children, and the developer collects no data from anyone, of any age.

## Changes

Changes to this policy are committed to this file, in
[the public repository](https://github.com/alexey1312/reachy-mini-swift), with the full history visible.

## Contact

Aleksei Kakoulin — akakoulin.dev@gmail.com, or an issue on
[GitHub](https://github.com/alexey1312/reachy-mini-swift/issues).
