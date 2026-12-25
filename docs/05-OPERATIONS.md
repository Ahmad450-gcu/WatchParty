# Operations

How to handle reports and incidents once other people use the app.

## Access

Set `OPERATOR_KEY` as a Worker secret, at least 32 random characters. Without it every operator address answers "not found". Set `ALERT_WEBHOOK` to receive severe reports straight away. The alert contains only the report number and category.

Send the key as `Authorization: Bearer <key>`. Every change needs a `note` with the reason, and is recorded in the log.

| Action | Request | Body |
|---|---|---|
| Open reports, severe first | `GET /v1/operator/reports` | |
| Recent operator actions | `GET /v1/operator/log` | |
| Close a report | `POST /v1/operator/reports/:id/resolve` | `{"note"}` |
| Suspend or restore someone | `POST /v1/operator/users/:id/suspend` | `{"suspended", "note"}` |
| Remove someone's picture | `POST /v1/operator/users/:id/remove-picture` | `{"note"}` |
| Close a room | `POST /v1/operator/rooms/:id/close` | `{"note"}` |
| Switch a feature on or off | `POST /v1/operator/flags/:name` | `{"enabled", "note"}` |
| Block or allow a word in chat | `POST /v1/operator/terms/:word` | `{"enabled", "note"}` |

The `websites` flag switches off videos from websites outside the built-in services, if one is ever abused.

## What to expect

- **Suspension** disconnects the person from every room at once and voice call at once, and refuses their next request.
- **Features** are `rooms`, `calls` and `streaming`. The server refuses new rooms and calls immediately. Running apps stop showing streaming services within 5 minutes.
- **Blocked words** reach open rooms within 5 minutes. The list starts empty and has to be filled before a public launch.

## Not covered yet

Backups and a tested restore, monitoring, crash reports, and a staffed contact address.
