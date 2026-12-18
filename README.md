# Flash for Apple Watch

Your Flash, on your wrist. Talk to your chats, your sparks and their
team chats, by voice or Scribble, from an Apple Watch.

It talks to [Flash](https://github.com/Natuworkguy/Flash) running on
your own computer. Nothing goes anywhere else.

## What it does

- **Your spark on your wrist.** One spark sits on top of the first
  screen, glowing in its colour: what it is doing, a mic to message it,
  and a button to call it. Tap it for its messages. On the watch face,
  three shortcuts: the spark (the spark face), Message (straight to
  speaking to it) and Call. Pick the spark in Settings, On your wrist.
- **The spark face.** The date and the next timer beside the watch's
  own time, over your spark in its glow, with Message and Call; it dims and holds still with
  the wrist down. Open it from the first screen or the spark shortcut on
  the watch face, or turn on Settings, Open on the spark face. watchOS
  lets no app make a watch face of its own, so to keep it up like one,
  set Settings, General, Return to Clock, Flash, Return to App on the
  watch, and put the three shortcuts on a face such as Modular.
- **Chats.** Start a new chat by speaking, pick up any earlier one, and
  read the whole conversation, with Flash's steps folded into a line.
  New chat first asks, as rows of circles, which project it works in,
  whether it is a private chat (never kept, nothing learned from it) and
  its permission mode (Ask first, Careful, Auto, and UltraAuto once it
  is allowed in Flash). Three dots rise and fall while Flash types or
  thinks.
- **Projects.** Chats are grouped by project: the first screen lists the
  projects with chats in them, each with its chats and a New chat that
  starts there, and All chats shows them under their projects.
- **Approvals.** When Flash asks before it does something, Allow or Deny
  it from your wrist. A turn that is going the wrong way can be stopped.
- **Sparks.** See what each spark is doing and which ones need you.
  Approve or deny what a spark waits on, run it now, pause it, or start
  a chat with it.
- **Team chats.** Read and write in your teams' chats. Reply to a
  message, react to it, and see every earlier version of a message a
  spark edited.
- **@mentions.** The @ button by a chat's or team chat's message box
  lists your sparks: pick one to @mention it in your next message. Or
  just say it: "at Engineer, check the build" (at the start, or after a
  comma or full stop) or "@Engineer" anywhere becomes @engineer-spark,
  and Flash brings that spark in as it does from the page.
- **Read aloud.** Any reply, read out in Flash's own voice when your
  computer has one, or the watch's. New replies can be read out as they
  arrive.
- **Notifications** for replies, for questions Flash is waiting on, for
  Flash's own notifications and for a spark mentioning you. While the app
  is open they come at once; closed, watchOS lets it check a few times an
  hour. Tap one to open its chat.
- **Calls.** When a spark calls you, the watch rings: taps on your wrist,
  who is calling and why, and Answer or Decline. Picked up, the spark
  speaks first, in its own voice when your computer has one, and you
  talk back by dictation. Call any spark yourself from its page. While
  the app is open it rings at once; closed, a call still ringing when
  watchOS lets the app check comes as a notification with Answer and
  Decline, and one that rang out as a missed call.
- **Timers and alarms.** Ask Flash for one, from the wrist or anywhere:
  "set a timer for 10 minutes", "wake me at 6:45". Each counts down live with its ring; pause it, give it another
  minute, or cancel it. When one goes off the watch shows it over
  everything and plays the jingle chosen in Flash's settings and taps your wrist until you Stop or Snooze, and it rings
  on time even with the app closed.
- **Widgets** for the watch face and the Smart Stack: your next timer
  counting down with a ring that fills, or the next alarm, and "Ringing"
  while one rings. Tap it for the clock.
- **The briefing**: each card to read, hear or put away.
- **A tap on the wrist** when Flash finishes a reply or a spark posts in
  the chat you have open.

## Set it up

You need Flash on your computer, and a Mac with Xcode 16 or later to put
the app on your watch.

1. **Add the Watch panel to Flash.** In Flash, run:

   ```
   /extension install github@Natuworkguy/flash-watch
   ```

   A **Watch** row appears in the sidebar of Flash's web page.

2. **Let the watch reach Flash.** Start Flash's web page on your network
   (`flash --web --lan`, or `/web lan`), or turn on its public link in
   Settings to reach it from anywhere.

3. **Put the app on your watch.** Put your team in `watch/Local.xcconfig`
   (a free Apple ID works, signed in under Xcode, Settings, Accounts):

   ```
   DEVELOPMENT_TEAM = ABCDE12345
   ```

   The app is `com.natuworkguy.flash.watchkitapp` and its widgets
   `com.natuworkguy.flash.watchkitapp.widgets`. Add
   `FLASH_BUNDLE_ID = com.yourname.flash` there to use another.

   Then, with your watch on its charger and unlocked:

   ```sh
   scripts/watch.sh install
   ```

4. **Pair.** Open **Devices** in Flash's sidebar (or **Watch**): the Apple
   Watch section shows an address and a six digit code just for watches. Open Flash on the watch and type both. The code works
   once, for five minutes. With the extension installed, Flash is on your
   network whenever it starts, so there is nothing to turn on.

To try it in the simulator instead: `scripts/watch.sh sim`. A simulator
pairs as "(Simulator)", and any watch can be renamed under **Watch** in
Flash.

5. **Away from your Wi-Fi.** In the watch's Settings, tap **Reach from
   anywhere**. It turns on your computer's tunnel and learns its address,
   so there is nothing to type, and keeps the Wi-Fi address too. The
   watch uses whichever one answers, and goes back to the Wi-Fi when you
   are home. The same button is under **Watch** in Flash.

   **A tunnel of your own** works too: any tunnel or forwarded port
   that gives an `https` address and forwards to Flash on your computer
   (`localhost:7433`).

   1. Start your tunnel, pointed at `http://localhost:7433`.
   2. In Flash, open **Settings**, **General**, **Network**, and type
      the tunnel's address under **Your own public address**, like
      `https://flash.example.com`. (Or in the terminal:
      `/settings set general.public-address https://flash.example.com`.)
   3. Open Flash on the watch once while you are on your Wi-Fi. It learns
      the address within a minute, with nothing to type.

   Away from home, the watch then goes through your tunnel. A watch that
   is already paired gets in under any address with its own key; telling
   Flash the address is what lets the watch learn it, and lets you pair
   or open the page through it.

6. **More than one computer.** A watch can be paired with several
   computers running Flash. In the watch's Settings, tap **Pair another
   computer** and type that computer's address and code. Each one is
   listed under **Computers**; the watch talks to the one with a check,
   and a tap switches to another. Notifications come from the one in use.

## How it works

The watch signs in to Flash like another browser would, with a key of its
own. The code is how it gets that key: it ends when it is used, after five
minutes, or after five wrong tries. Each paired watch is listed under
**Watch** in Flash, where it can be signed out. Unpairing on the watch
forgets the key to the computer in use, and moves on to the next one
paired, if there is one.

On your Wi-Fi the watch talks to Flash over plain HTTP, like a phone on
the same network does. The public link is HTTPS. A tunnel gets a new
address each time it starts; the watch asks Flash for the current one
every minute, so it keeps up by itself. When the Wi-Fi address stops
answering, the watch asks Flash through the public link where it is now,
and if your computer's address changed, it takes the new one. Away from
home there is nothing to fix, so it only says it cannot reach your
computer.

## Layout

```
flash-extension.json   the Flash extension: the Watch panel
extension/watch.html   the panel: the code, the address, paired watches
watch/                 the watchOS app (made into a project by XcodeGen)
scripts/watch.sh       build, run in the simulator, install, screenshots
```

## License

MIT
