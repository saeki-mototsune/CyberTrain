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
cybertrain test               # every test, compiled into one program
cybertrain build              # dist/chat: the whole application
./dist/chat user admin EMAIL  # an administrator (bots, deleting rooms)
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
| Bots that post and read with a token | `Api::MessagesController`, `Admin::BotsController` |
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

An administrator creates a bot at `/admin/bots` and gets its token. The
bot then posts to any room but a direct one (joining it on the way) and
reads its last twenty messages:

```sh
curl -H "Authorization: Bearer $TOKEN" -H "Content-Type: text/plain" \
     --data "Deployed v1.2" http://127.0.0.1:3000/api/rooms/1/messages
curl -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
     --data '{"body":"Build green"}' http://127.0.0.1:3000/api/rooms/1/messages
curl -H "Authorization: Bearer $TOKEN" http://127.0.0.1:3000/api/rooms/1/messages
```

A JSON body reaches the controller as `params[:body]`, as in Rails (the
framework reads `application/json` bodies into `params`), and the tests
send one with `post ..., as: :json`.

The API controller is outside CSRF (`skip_forgery_protection`): its
callers are programs with a credential of their own, which
`authenticate_or_request_with_http_token` checks.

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
