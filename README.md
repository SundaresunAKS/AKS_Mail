# AKS Mail (Android)

Android version of the Python email management and approval workflow, written in Flutter. The phone
does everything itself; no server or PC is needed.

The app checks a mailbox over IMAP or POP3 and keeps the 50 most recent emails, which you can read
in a mail-client style view. It detects forwarding requests ("Hi Sundar, please forward emails from
X to Y"), lets you approve or deny each request, and can reply to the requester at each step.
After approval, mail from the source is forwarded to the requesters automatically. **Every automated
email is copied to your own address.**

## Build and install

The build uses the toolchain in `C:\devToolsAndroid` (Flutter, Android SDK, JDK 17).

```bat
build_apk.bat            :: build build\app\outputs\flutter-apk\app-release.apk
build_apk.bat install    :: build and install on the phone connected through adb
```

Tests: `call C:\devToolsAndroid\env.bat` then `flutter test`.

## Screens

| Tab | What it does |
|---|---|
| Emails | Opens first. The 50 most recent incoming emails with the time of each mail. Tap one to read it. |
| Approvals | Pending, approved and closed requests. Approve (with an optional confirmation email), deny, revoke or delete. |
| Rules | Active forwarding rules. Switch them on or off, delete them, or add one by hand (address or `@domain`). |
| Activity | History of everything the app did, and emails that failed to send (retry or discard). |
| Settings | Mail account, request phrase, check intervals, notifications, app lock, light/dark theme. |

## How it behaves

- **Reading mail:** the mailbox is never changed. IMAP does not mark mail as read; POP3 never
  deletes. On first use only the newest 50 messages are taken.
- **Mail view:** HTML mail is shown as the sender formatted it. Scripts never run, and pictures
  loaded from the internet stay hidden until you tap "Show pictures" (they are used to track
  opens). Links ask before opening in the browser. Attachments can be opened in another app or
  saved to the Downloads folder; they are kept on the phone while the mail is among the latest 50.
- **Checking:** while the app is open it checks at the interval you choose (default 1 minute). When
  it is closed, Android runs a background check at the interval you choose (1 to 15 minutes).
  Android decides the exact time and may delay it to save battery.
- **Notifications:** one per new email, with the sender, subject and first lines; tapping it opens
  that email. More than five at once become a single summary. New forwarding requests have their
  own notification, which opens the Approvals tab.
- **App lock:** optional. Asks for fingerprint, face or the phone's screen lock when the app is
  opened or has been in the background for more than 20 seconds.
- **Replies to requesters:** off by default. Under Settings > Replies to requesters you can switch on
  a reply when a request arrives, when you approve and when you deny, and write your own wording.
- **Requests:** a request with no "to" address forwards to the person who sent it. A repeat of a
  request that is already pending or approved is ignored.
- **Forwarding:** when several approved requests match one incoming mail, a single mail is sent
  with all requesters in To and your address in Cc. Status and confirmation replies keep your
  address in Bcc.
- **Loop prevention:** mail from your own address, and mail carrying the
  `X-Auto-Forwarded-By` header, is ignored.
- **Sign-in failures:** if the mail server rejects the sign-in, checks pause until you change the
  mail account. This stops the server from blocking the device for repeated failed sign-ins.
- **Send failures:** network errors are retried three times; a message that still fails is kept
  under Activity > Failed.
- **Password:** stored encrypted on the device (Android Keystore). Everything else is in a local
  database on the phone.

## Differences from the Python version

- There is no web server or desktop UI; the app is the admin interface.
- There is no synchronization between instances. The phone app and the Python app keep separate
  data. Do not run both against the same mailbox at the same time, or requesters will get two
  replies and forwarded mail will be sent twice.
- The Python version still sends one forward per requester with the self-copy in Bcc.

## Code layout

| Path | Responsibility |
|---|---|
| `lib/core/models.dart` | Settings and data classes |
| `lib/core/settings_store.dart` | Preferences and secure password storage |
| `lib/core/database.dart` | SQLite: emails, requests, rules, activity log, failed sends; attachment files |
| `lib/core/request_parser.dart` | Request detection |
| `lib/core/mail_reader.dart` | IMAP and POP3 reading |
| `lib/core/mail_sender.dart` | SMTP sending with the mandatory self-copy |
| `lib/core/workflow_engine.dart` | Ingestion, pending replies, approvals, forwarding |
| `lib/core/background.dart` | Background checks and notifications |
| `lib/core/app_lock.dart` | Fingerprint / face / screen-lock prompt |
| `lib/core/device_files.dart` | Opening and saving attachments (Android side in `MainActivity.kt`) |
| `lib/core/app_controller.dart` | App state for the screens |
| `lib/ui/` | Screens (`email_view.dart` is the mail view) |
| `test/` | Parser tests, a full workflow test against a local POP3/SMTP test server, UI tests |
