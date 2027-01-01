# Flash for Apple Watch

Your Flash, on your wrist. Talk to your chats, your sparks and their
team chats, by voice or Scribble, from an Apple Watch.

It talks to [Flash](https://github.com/Natuworkguy/Flash) running on
your own computer. Nothing goes anywhere else.

## What it does

- **Your spark on your wrist.** One spark sits on top of the first
  screen, glowing in its colour: what it is doing, a mic to message it,
  and a button to call it. Tap it for its messages. On the watch face,
  three shortcuts: the spark (its messages), Message (straight to
  speaking to it) and Call. Pick the spark in Settings, On your wrist.
- **Widgets Flash makes.** Ask Flash for one in any chat ("a countdown
  to the trip", "my steps as a ring") and it shows on the watch face
  and in the Smart Stack with Made by Flash, drawn the same way as on
  the iPhone. The watch app brings them over by itself; each one is
  ready to pick when you edit the face.
- **Talk to Flash.** Tap Talk (or double tap your fingers on a watch
  that has it) and just speak: the watch records you and Flash on your
  computer hears it with its own listening model, the one its page and
  voice mode use, then sends it once you stop talking. Talk to Flash on
  the first screen starts a new chat this way, and the Talk shortcut on
  the watch face opens Flash already listening. Typing, Scribble and the
  watch's own dictation are one tap away beside it. Off in Settings,
  Talking, Reply goes back to the watch's dictation.
- **AirPods and headphones.** Pair AirPods in the Watch's Bluetooth
  settings and select them as the Watch's audio output. Flash Settings,
  Headphones shows the active headset and its Watch output volume; tap
  Watch volume to change it with the Digital Crown. The selected route
  and volume are also reported to Flash's Connectors, Headphones while
  the Watch app is open. On watchOS 11 or newer, turn on Prefer headset
  mic to use the selected Bluetooth headset for Talk and calls if watchOS
  offers that input; otherwise Flash uses the Watch microphone. AirPods
  listening modes and earbud/case battery remain in the Watch's own
  controls; watchOS does not provide Flash an API to change them or read
  their battery individually.
- **Hands-free calls.** On a call with a spark, the mic opens by itself
  when it's your turn, and what you say goes once you stop. Double tap
  your fingers to answer a call.
- **Siri asks Flash.** Say "Hey Siri, ask Flash", then what you want,
  with nothing to set up. Siri says the reply back; ask again within five
  minutes and it goes on in the same chat. When Flash needs a yes or no
  on the way, Siri asks you for it. Also "Is Flash done", "Stop Flash",
  "Get my Flash briefing", "Tell Scout in Flash" (one of your sparks),
  "Pause Flash music" and "Talk to Flash". All of them are in the
  Shortcuts app, and any can go on an Ultra's Action button: Settings,
  Action Button, Shortcut.
- **Answer from the notification.** A reply's notification has Reply,
  by voice or Scribble, and a question's has Allow and Deny, with no
  need to open the app.
- **The remote.** While something plays on your computer (Flash's own
  player, or a music app on a Mac), it shows on the first screen. Open
  it for play and pause, the song before and after, and the volume on
  the Digital Crown, with a tick on your wrist for each step. A double
  tap of your fingers plays or pauses. With the player turned off in
  Flash's settings it stays away, and Siri still pauses what Flash plays.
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
- **Timers and alarms ring as the watch's own.** Ask Flash for one, from the wrist or anywhere:
  "set a timer for 10 minutes", "wake me at 6:45". The app has no timer screen of its own: the next one rings as
  the watch's own alarm, with watchOS's alarm alert and its Stop, even with the app closed, and the rest as
  notifications with Stop and Snooze. Stop or Snooze one here and it stops in Flash, everywhere. When your iPhone
  rings Flash's timers as its own alarms, their alert comes to the watch and the watch leaves the ringing to it.
- **Widgets** for the watch face and the Smart Stack: the spark on your wrist, and Talk.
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
