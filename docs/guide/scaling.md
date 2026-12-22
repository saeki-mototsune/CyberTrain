---
description: "Running a CyberTrain application as more than one process: the server, worker and feeds roles, more processes on one port, several servers on MySQL."
---
# Several processes and servers

One process serves a first deployment. This page gathers what changes when an
application runs as more than one: the roles a process can take, more
processes on one server, and several servers sharing one MySQL database.

## One process to start with

`./<app> server` does everything by default: HTTP, the stream endpoint and,
unless `CYBERTRAIN_WORKER=0`, the job threads, the scheduled tasks and the
WebSocket feeds. A first deploy needs nothing more, on SQLite or on MySQL.
Add processes when one CPU core is no longer enough, or when jobs and feeds
should not share the web process.

## Process roles

The same binary runs in three roles, from the same image and on the same
database:

| Command | Runs |
| --- | --- |
| `./<app> server [PORT]` | HTTP and the stream endpoint; the jobs, scheduled tasks and feeds too, unless `CYBERTRAIN_WORKER=0` |
| `./<app> worker` | The job threads and the scheduled tasks |
| `./<app> feeds [NAME...]` | The WebSocket feeds, all of them or the named ones |

A typical split is `server` processes with `CYBERTRAIN_WORKER=0` behind the
proxy, one or more `worker`s, and `feeds` if the application subscribes to
any. `cybertrain new` writes the roles into `config/deploy.yml` for Kamal,
the `worker` one commented out until `cybertrain generate job` or
`generate authentication` adds the jobs subsystem.
[Process roles](background-and-operations.md#process-roles) has the details.

## More processes on one server

<!-- list: points -->
- **One port.** With `CYBERTRAIN_REUSE_PORT=1` each process listens with
  `SO_REUSEPORT`, and the Linux kernel splits the connections between them
  (macOS binds but does not distribute). The binary does not start other
  processes itself: systemd or the container runtime starts each one. On `examples/blog`'s article
  page one process gave about 9,100 requests per second, two about 16,000
  and four about 27,600.
- **One SQLite file.** The processes on the server share it. SQLite has one
  writer, so reads scale with the processes and writes do not.
- **Jobs, tasks and feeds run once.** Each job is claimed by one process,
  and the scheduled tasks and each feed run in one process at a time, the
  holder of a lease in `cybertrain_leases`; the others wait and take over
  when it stops ([Several workers, at least once, shutting
  down](background-and-operations.md#several-workers-at-least-once-shutting-down)).
- **Rate limits are shared.** `rate_limit` counts in the database, so every
  process counts together; only a limit declared with `store: :memory`
  counts per process.
- **`SPINEL_WORKERS` stays at 1.** Add processes instead.

The systemd units are in [docs/deploy.en.md, "Running several
processes"](../deploy.en.md#running-several-processes), and the Kamal roles
in [docs/deploy-kamal.md](../deploy-kamal.md).

## Several servers on MySQL

An application built for MySQL (`cybertrain new --database=mysql`) runs on
any number of hosts that share one database, and keeps the guarantees it
has in one process:

<!-- list: points -->
- **Jobs.** Each job is claimed by one process (`FOR UPDATE SKIP LOCKED`),
  and a kind's `concurrency:` limit holds across all of them. A job still
  runs at least once, so write it to be safe to run again.
- **Streams.** Every process's subscribers receive each stream message once
  and in id order, a broadcast made inside a transaction included
  ([How a broadcast reaches a page](realtime.md#how-a-broadcast-reaches-a-page)).
- **Scheduled tasks and feeds.** One process at a time runs the scheduled
  tasks, and one runs each WebSocket feed; another takes over when it stops.
- **Time.** The framework's times (a job's `run_at`, heartbeats, leases, the
  cache's expiry) come from the database server's clock, which each process
  measures once a minute, so a host whose clock is off does not shift them.

On SQLite the database is a file on one host: keep to one server, with as
many processes on it as above.

## What to plan for

<!-- list: checklist -->
- Connections: each process opens up to `pool_size` (4) connections, so keep
  the number of processes times 4 under the MySQL server's
  `max_connections` (151 by default).
- Files: what is written to `storage/` stays on the server that received it.
  With several servers, keep attached files in
  [S3-compatible storage](attachments.md#s3-compatible-storage).
- The first user: the `--invite-only` setup token lives in the memory of the
  process that printed it, so create the first user (or run `./<app> user
  EMAIL`) before you add servers.
- Clocks: keep NTP on all the same; a process logs a warning when its clock
  is more than 5 s off the database server's.
- Transactions that broadcast: keep them short. A broadcast whose
  transaction stays open for more than 10 s no longer holds the other
  processes' streams, and is delivered late, out of id order, with a warning.
- One primary: multi-primary clusters are not supported. Read replicas are,
  for model reads ([Read replicas](models.md#read-replicas)).

The MySQL settings themselves, `DATABASE_URL` and TLS among them, are in
[Configuration, "MySQL"](configuration.md#mysql).

## Running more copies

<!-- list: points -->
- **Kamal.** List more hosts under a role in `config/deploy.yml`; every role
  runs the same image ([docs/deploy-kamal.md](../deploy-kamal.md)).
- **AWS Fargate and Cloud Run.** Raise the service's desired count or
  maximum instances, once the points above are planned
  ([docs/deploy-cloud.md](../deploy-cloud.md)).
- **systemd.** Part 9 of [docs/deploy.en.md](../deploy.en.md) adds processes
  on one server and splits the roles.
- **Beside Rails.** With cybertrain-rails, each Rails host runs its own
  CyberTrain server beside it; on MySQL they share jobs, streams, scheduled
  tasks and feeds as one application ([Deploy both](migrating-from-rails.md#deploy-both)).
