# Chat

A group chat in the spirit of [37signals' Campfire](https://github.com/basecamp/once-campfire)
(MIT licensed), rebuilt on cybertrain to show what one compiled binary
does for a realtime application: rooms, direct messages, live delivery
over Server-Sent Events, unread marks, reactions, search and a bot API,
with no Redis, no Action Cable server and no Ruby at run time. It takes
nothing of Campfire's code, name or artwork; the features below follow
its behaviour.

```sh
cd examples/chat
cybertrain db migrate
cybertrain server             # http://127.0.0.1:3000, then /sign_up
cybertrain test               # every test under CRuby, nothing compiled
cybertrain test --compiled    # the same tests as Spinel compiles them (slow)
cybertrain build              # dist/chat: the whole application
./dist/chat user:admin EMAIL # an administrator (bots, deleting rooms)
```

Sign up in two browsers (or one ordinary and one private window) and
talk: each message reaches the other page within about a tenth of a
second.

## What it does

| Feature | Where |
| --- | --- |
| Open rooms (everyone is in them, newcomers too) and closed rooms (the people chosen) | `Room`, `RoomsController`, `User#join_open_rooms` |
| Direct messages between people, named after the others | `DirectsController`, `Room.direct_between`, `RoomsHelper#room_title` |
| Messages delivered live to every open page of the room; edits and deletions too | `RoomActivity.posted` / `.edited`, `MessageComponent`, `turbo_stream_from @room` |
| Earlier messages, fifty at a time, as the page scrolls up | `MessagesController#index` into a lazy `turbo_frame_tag` |
| Unread rooms in bold in the sidebar, updated live | `RoomActivityJob`, `Sidebar` concern, the user's own stream |
| How much a room involves you: every message, mentions only, nothing, hidden | `Membership#notified_by?`, `InvolvementsController` |
| @mentions of a member's whole name, links, line breaks | `MessageFormat` |
| Boosts: a short reaction, given or taken back with one click | `BoostsController`, `messages/_boosts` |
| Search of the messages in your rooms | `SearchesController` (`where_like`) |
| Bots that post, read, edit, delete and boost with a key in the path | `Messages::ByBotsController`, `Messages::Boosts::ByBotsController`, `Admin::BotsController` |
| Bot webhooks: a mention of a bot (or a direct message to it) is POSTed to it, and its reply posted | `Webhook`, `BotWebhookJob`, `Message#webhook_recipients` |
| English and Japanese | `config/locales/en.yml`, `ja.yml` |

Sign-in, sign-up, password reset, lockout and the account page are what
`cybertrain generate authentication` wrote, with a display name added.

## How the realtime part works

Every page of a room subscribes to the room's stream
(`<%= turbo_stream_from @room %>`) and every signed-in page to the
user's own sidebar stream (`Sidebar.stream_name`, signed, so no one else
can subscribe to it). Posting a message:

1. `MessagesController#create` saves it and calls `RoomActivity.posted`,
   which renders `MessageComponent` once and broadcasts it to the room
   (`Cybertrain::Stream.broadcast_append_to`). A broadcast is a row in
   the database, so it reaches the pages held by any server process.
2. The form is answered with a Turbo Stream that empties the composer
   (`create.turbo_stream.erb`); the message itself reaches the poster's
   page through the room's stream, like everyone else's.
3. `RoomActivityJob` (queued in the same request, run by the job threads
   of `./chat server` or by `./chat worker`) marks the room unread for
   the members it concerns and redraws their sidebar entry over their
   own streams.

A broadcast is the same HTML for everyone, so it cannot say "this is
yours". Every copy of a message carries its author's id; the page's
script (`app/javascript/application.js`) shows the edit and delete
controls on the viewer's own messages and shows times in the viewer's
time zone. The server checks the author on every edit and delete.

## The bot API

As in the original, an administrator creates a bot at `/admin/bots` and
gets its key, `<id>-<token>` (a 12-character token; "Reset key" makes a
new one). The bot puts the key in the path and sends the message as the
request's whole body. It posts to any room but a direct one it is not
in (joining it on the way), reads its last twenty messages, edits or
deletes its own, and boosts messages (an emoji or a word, up to 16
characters) and takes its boosts back:

```sh
curl --data "Deployed v1.2" http://127.0.0.1:3000/rooms/1/$BOT_KEY/messages   # 201, Location
curl http://127.0.0.1:3000/rooms/1/$BOT_KEY/messages                          # JSON
curl -X PUT --data "Deployed v1.3" http://127.0.0.1:3000/rooms/1/$BOT_KEY/messages/42
curl -X DELETE http://127.0.0.1:3000/rooms/1/$BOT_KEY/messages/42
curl --data "👀" http://127.0.0.1:3000/rooms/1/$BOT_KEY/messages/42/boosts    # 201, the boost as JSON
curl -X DELETE http://127.0.0.1:3000/rooms/1/$BOT_KEY/messages/42/boosts/7
```

A bot can also have a webhook URL (set when it is made, or with "Edit"
on `/admin/bots`). Bots join the open rooms as people do; a message that
mentions a bot in its room (`@Deploy Bot status?`), and every message
in a direct room with it (its profile page starts one), is POSTed to
the URL as JSON by `BotWebhookJob`, as in the original:

```json
{"user":    {"id": 1, "name": "Ann Lee"},
 "room":    {"id": 1, "name": "general", "path": "/rooms/1/<bot key>/messages"},
 "message": {"id": 42, "body": {"html": "...", "plain": "status?"}, "path": "/rooms/1/messages/42"}}
```

`body.plain` leaves out the mention of the bot. A 200 answer whose body
is `text/plain` or `text/html` is posted to the room as the bot (as
text; an empty body posts nothing, for a bot that answers later through
`room.path`). A bot that cannot be reached, or does not answer within 7
seconds, gets a message saying so. The request goes through
`Cybertrain::HttpClient`, with private addresses allowed as in the
original: only an administrator sets the URL. Replies that are files
(the original posts them as attachments) post nothing, as this chat has
no attachments.

A wrong key answers 404. The key is in the path, as in the original, so it can
end up in access logs: treat logs as secret, and reset a key that may have
leaked. The bot controller is outside CSRF
(`skip_forgery_protection`): its callers are programs with a credential
of their own, the key, which `User.authenticate_bot` checks. Users have
a `role` (`enum :role, %i[member administrator bot]`), as in the
original: `./chat user:admin EMAIL` makes someone an administrator.

## Turbo

Turbo 8.0.12 is kept in `vendor/javascript/@hotwired/turbo.js` (from the
MIT licensed `@hotwired/turbo` package) and pinned in
`config/importmap.rb`, so the binary serves everything a page needs and
the Content Security Policy allows scripts from this origin only.
`cybertrain importmap pin @hotwired/turbo --download` updates it.

## Not built

Campfire's file attachments with previews, link unfurling, Web Push
notifications, custom emoji, typing indicators, account branding and
the importer are left out. Attachments would follow
`cybertrain generate attachment`, and typing indicators a WebSocket
subscription (`turbo_stream_from ... ws: true`) with a small endpoint.
