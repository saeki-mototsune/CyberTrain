# Tutorial: from `cybertrain new` to production

English translation of [deploy.md](deploy.md) (Japanese). It walks you from
creating an app with `cybertrain new` to running it on an Ubuntu server with
HTTPS, in order, with commands you can copy and paste.

This is where you end up:

```
browser ──HTTPS──▶ Caddy (:443, obtains certificates automatically)
                     ├─ public/ is dist/public/: Caddy serves static files itself
                     └─ everything else ──HTTP──▶ dist/notes (127.0.0.1:3000, systemd)
                                                    └─ /srv/notes/shared/production.sqlite3
```

- `cybertrain build` compiles the app into a single native binary
  (`dist/notes`). The views (`app/views/`) and the files of `public/` are
  embedded into the binary at build time. `public/` is also copied to
  `dist/public/`, which Caddy serves in this setup. The binary links the
  system's SQLite (and libc), so it has to be built on the same OS and CPU as
  the machine that runs it. That is why this tutorial **keeps the repository
  on the server and builds there** (the way least likely to trip you up).
- The server does not speak TLS, and speaks HTTP/2 only as cleartext h2c with
  prior knowledge, so Caddy sits in front of it for HTTPS and HTTP/2 to browsers.
- The database is one SQLite file. The setup assumes a single server.
- Shipping it with Docker and [Kamal](https://kamal-deploy.org) is covered in
  [part 8](#part-8-deploying-with-kamal). `cybertrain new` also writes a
  `Dockerfile` and `config/deploy.yml`, so if you can install Docker on the
  server, you can use that instead of parts 3 to 6.
- Running it on AWS Fargate or Google Cloud (Cloud Run, Compute Engine) is
  covered in [deploy-cloud.md](deploy-cloud.md).

## Names used in this document

Replace them with your own values; they appear as-is in the commands.

| Item | Value in this document |
| --- | --- |
| App name (what you pass to `cybertrain new`: lowercase letters, digits and `_`) | `notes` |
| Domain | `notes.example.com` |
| The app's GitHub repository (private is fine) | `YOUR_GITHUB/notes` |
| Server | Ubuntu 24.04 LTS, x86-64 or arm64, 1 GB of memory or more |
| CyberTrain version | `X.Y.Z` (what `cybertrain version` prints; the CLI and the framework share it) |
| Spinel version | `SPINEL_TAG` (what `cybertrain setup` installs and `cybertrain doctor` prints after `pinned to Spinel`; `Cybertrain::SPINEL_TAG` in [cybertrain/version.rb](../cybertrain/version.rb), the same as `SPINEL_TAG` in [CI](../.github/workflows/ci.yml)) |

---

## Part 1: Your development machine

Your machine is assumed to run Linux or macOS (on Windows, the same steps
work in Ubuntu under WSL2).

### 1-1. Packages

In 1-3 the `cybertrain` command builds and installs Spinel by itself.
Building Spinel needs a C compiler, make, git and curl; building the app needs
the SQLite and zlib headers and libraries. `cybertrain setup` checks for both
before it starts, so install them now.

Ubuntu / Debian:

```sh
sudo apt update
sudo apt install -y build-essential git curl libsqlite3-dev zlib1g-dev libssl-dev libjemalloc-dev ruby-full ruby-dev
```

macOS: `xcode-select --install` (installs a C compiler, make, git, curl and
the SQLite and zlib headers).

jemalloc (`libjemalloc-dev`; `brew install jemalloc` on macOS) is needed only
if you turn on `allocator = "jemalloc"` in 2-2.

OpenSSL (`libssl-dev`; `brew install openssl@3` on macOS) is required: every
app links it, since the session cookie is encrypted with it. Install it
before Spinel, which builds its openssl package only when the headers are
there (a Spinel built without them needs `cybertrain setup --force`). On
macOS, point the compiler at Homebrew's OpenSSL (keg-only):
`export LIBRARY_PATH="$(brew --prefix openssl@3)/lib" CPATH="$(brew --prefix openssl@3)/include"`.

The `cybertrain` command is a gem, so it needs Ruby 3.2 or newer (the server
needs it too, since it runs `cybertrain build`; the app itself runs without
Ruby). Ubuntu 24.04's `ruby-full` is 3.2. The Ruby that comes with macOS is
too old: install one with Homebrew (`brew install ruby`), rbenv, mise or
similar.

Building Spinel also needs Ruby's `prism` gem. Ruby 3.3 and newer bundle it,
so there is nothing to do. On Ruby 3.2 (Ubuntu 24.04's `ruby-full`), run
`gem install prism` in 1-2; it builds an extension, so it needs the
`ruby-dev` (Ruby's development headers) in the `apt install` above.

### 1-2. Install the cybertrain CLI

```sh
gem install cybertrain
gem install prism    # Ruby 3.2 only (3.3 and newer bundle it)
cybertrain version
```

The gem holds only the `cybertrain` command (neither the framework nor
Spinel). This command installs Spinel in 1-3.

### 1-3. Install Spinel

```sh
cybertrain setup
```

This builds Spinel `SPINEL_TAG`, the release `cybertrain` pins, from its
GitHub release tag (in [saeki-mototsune/spinel](https://github.com/saeki-mototsune/spinel),
the fork of matz/spinel that carries the fixes CyberTrain needs ahead of an
upstream release) and installs it into `~/.cybertrain/spinel/SPINEL_TAG/`
(`git clone` → `make deps` → `make -j` → `make install`). It happens once and
takes a few minutes (about 5 minutes on a 4-core machine; `make -j` runs one
job per CPU, so fewer CPUs take longer). CI installs Spinel with the same
`cybertrain setup`.

- If a tool is missing (git, make, curl, a Ruby that loads the `prism` gem,
  a C compiler, or the SQLite, zlib or OpenSSL headers and libraries), it
  stops before building and prints what is missing and the command that
  installs it.
- Each step's output goes to the log
  `~/.cybertrain/log/spinel-SPINEL_TAG-build.log`. When a step fails, the end
  of the log is printed.
- If it is already installed (in `~/.cybertrain`, or a `spinel` of the same
  release is on PATH), it prints `nothing to install` and does nothing. To
  rebuild the one in `~/.cybertrain`, run `cybertrain setup --force`.
- The install, `~/.cybertrain/spinel/SPINEL_TAG/`, is about 50 MB (measured
  on Linux x86-64). During the build only, the source and intermediate files
  take about 220 MB in `~/.cybertrain/src/spinel-SPINEL_TAG/`; they are deleted
  when the build succeeds.

`cybertrain doctor` checks the prerequisites (one line each for git, make,
curl, prism, fiddle, cc, SQLite, zlib, OpenSSL and Spinel; anything missing
says `MISSING`, followed by the command that installs it). `fiddle` matters
only on the development machine: `cybertrain server`'s CRuby preview needs
it, and without it the server runs the compiled binary only. The production
server does not need it.

`cybertrain new`, `db`, `server` and `build` find and use this Spinel by
themselves, so you need no PATH setting. To run `spin` directly,
`cybertrain spin ...` works too (for example
`SPIN_DEBUG=1 cybertrain spin run gen -- --check`; `SPIN_DEBUG=1` is the mode
the CLI builds the generator in, so the generator is not compiled a second
time). Only if you want to type `spin` as is, put `~/.cybertrain/bin` on
your PATH (`~/.zshrc` for zsh). `~/.cybertrain/bin` holds `spinel` and `spin`
links to the release in use, so nothing needs changing when the release moves
on. When `cybertrain setup` installs Spinel itself, it prints the same
`export PATH=...` line.

```sh
echo 'export PATH="$HOME/.cybertrain/bin:$PATH"' >> ~/.bashrc
source ~/.bashrc
spinel --version
```

It is right when the word after `spinel` is `SPINEL_TAG` (it prints
something like `spinel SPINEL_TAG (1a2b3c4d) [gcc ...]`; the
parentheses hold the commit).

**Note: installing it by hand**

Instead of `cybertrain setup`, you can build and install Spinel yourself. The
steps are the same as `cybertrain setup`'s (and so is the need for a Ruby
that loads the `prism` gem).

```sh
git clone --depth 1 --branch SPINEL_TAG https://github.com/saeki-mototsune/spinel.git ~/src/spinel
cd ~/src/spinel
make deps
make -j"$(nproc 2>/dev/null || sysctl -n hw.ncpu)"
make install PREFIX="$HOME/.local"
```

To have `cybertrain` use it, do one of these:

- Put `~/.local/bin` on your PATH
  (`echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc`). If
  `spinel --version` says `SPINEL_TAG`, `cybertrain` uses the one on PATH.
  If it is another release, `cybertrain` ignores it and installs its own into
  `~/.cybertrain`.
- Name the install location in an environment variable (add
  `export CYBERTRAIN_SPINEL_HOME="$HOME/.local"` to `~/.bashrc`). If the
  `spinel` there is not `SPINEL_TAG`, it stops with an error.

---

## Part 2: Create the app

### 2-1. `cybertrain new`

```sh
cd ~/src
cybertrain new notes
cd notes
git init -b main
```

If you installed Spinel in 1-3, `cybertrain new` uses it as is (if not, it
installs it first).

### 2-2. Check the framework reference

`cybertrain new` writes into `spin.toml` the framework of the same version
as the CLI (a GitHub tag).

```toml
[package]
name = "notes"
version = "0.1.0"
# jemalloc is another malloc for a server: between no gain and 1.4 times
# the requests per second on examples/blog, depending on the run
# (docs/benchmark.md). Building then needs its development package
# (libjemalloc-dev on Debian/Ubuntu, `brew install jemalloc` on macOS).
# allocator = "jemalloc"

[dependencies]
cybertrain = { git = "https://github.com/saeki-mototsune/cybertrain", ref = "vX.Y.Z" }
```

Remove the `#` in front of `# allocator = "jemalloc"` and the app is built
linking jemalloc instead of glibc's malloc. The server makes a great many
small allocations per request. On examples/blog the gain differed between the
two recorded runs: 1.3 to 1.4 times the requests per second on the dynamic
pages on 2026-10-09, and within the run-to-run spread in the latest one,
2026-11-24 ([benchmark.md](benchmark.md)); an earlier run, 2026-11-05, had
the POST 18% faster on one core. Measure it on your
own app before relying on it. Both your machine and the server then need `libjemalloc-dev`
(installed in 1-1 and 3-2); without it the build stops with
`cannot find -ljemalloc`.

`new` then ran `spin lock` and `spin run gen`. The framework is fetched into
spin's cache (`~/.cache/spin/packages/`) and the commit used is pinned in
`spin.lock`. None of the framework's code goes into the app's repository.
Commit `spin.toml` and `spin.lock`, and the server builds with the same
commit (the role Gemfile.lock plays).

### 2-3. Build the pages

```sh
cybertrain generate scaffold note title:string body:text
```

Make the note list the home page. `config/routes.rb`:

```ruby
Rails.application.routes.draw do
  root "notes#index"
  resources :notes
end
```

Run the migration.

```sh
cybertrain db migrate
```

It is three steps: generate, migrate, generate again. gen takes
the new migration into `gen/migrations.rb`; the db tool (the
development `bin/db.rb`) creates `storage/development.sqlite3` and rewrites
`db/schema.rb`; and gen once more rebuilds `gen/` from
`db/schema.rb` and the routes.

### 2-4. Run it locally

```sh
cybertrain server
```

Open http://127.0.0.1:3000 and check that you can create, edit and delete
notes. In development, a saved Ruby change is answered at once by a CRuby
preview, and the compiled binary takes over when its background build
finishes; saving a view shows on the next request. Stop it with `Ctrl-C`.

### 2-5. (Optional) Using `*_url` helpers

The scaffold writes only `*_path` (relative paths such as `/notes/1`), so you
usually do not need this. If you use `note_url(@note)` and the like to put
absolute URLs in an email body or JSON, add the production origin at the end
of `config/app.rb` (the default is `http://localhost:3000`).

```ruby
Cybertrain.url_root = "https://notes.example.com" if Cybertrain.config.production?
```

### 2-6. A production rehearsal

Before going to the server, start the app locally the way production does
once; a missing setting shows up early.

```sh
cybertrain build
export CYBERTRAIN_SECRET_KEY_BASE="$(openssl rand -hex 32)"
export CYBERTRAIN_DATABASE="$PWD/dist/storage/rehearsal.sqlite3"
(cd dist && ./notes migrate && ./notes)
```

`cybertrain build` makes the binary `dist/notes`, with the views and `public/`
embedded, and `dist/public/`. In production, systemd starts the binary with `dist/` as
its working directory (5-1), so the rehearsal also runs `./notes` from inside
`dist/`. The static files served are then the ones embedded in the
binary, and the `storage/` used is `dist/storage/`. Because it enters
`dist/` in a subshell `( ... )`, your shell is still at the app's root after you stop it.
A built binary is in production mode by default, so you need not set
`CYBERTRAIN_ENV` (only to run it in development mode, start it at the app's
root with `CYBERTRAIN_ENV=development dist/notes`: that mode reads the views
from `app/views/` in the working directory, which `dist/` does not have. The
static files embedded in the binary are served first in that mode too). `./notes migrate` applies the migrations compiled into the
binary to `CYBERTRAIN_DATABASE`.

It is right when it starts like this:

```
=> Booting cybertrain X.Y.Z
=> production environment (1 worker)
* Listening on http://127.0.0.1:3000
```

Make sure the line `=> Watching app/, config/ and db/schema.rb for changes`
does **not** appear (if it does, it is running in development mode).

In the browser, open **http://localhost:3000** and try everything. In
production the session cookie has the `Secure` attribute, so the browser
sends it back only over HTTPS. As an exception, Chrome and Firefox treat
`localhost` as a secure context, so it works there; but opened as
`127.0.0.1`, or in another browser, form submissions get
`Invalid authenticity token` (403). In production Caddy serves HTTPS, so
this is not a problem.

When you are done, stop it with `Ctrl-C` and reset the environment.

```sh
unset CYBERTRAIN_SECRET_KEY_BASE CYBERTRAIN_DATABASE
rm -f dist/storage/rehearsal.sqlite3*
```

`dist/` is in the `.gitignore` that `cybertrain new` writes, so it is not
committed.

### 2-7. Commit and push to GitHub

`gen/` is generated code, but **commit it** (the build expects `gen/` to be
current already). Check that it is fresh before committing.

```sh
SPIN_DEBUG=1 cybertrain spin run gen -- --check   # no output and exit status 0 means fresh
git add -A
git commit -m "Create notes"
```

Create a private repository `YOUR_GITHUB/notes` on GitHub (without a README
or anything else) and push.

```sh
git remote add origin git@github.com:YOUR_GITHUB/notes.git
git push -u origin main
```

### 2-8. What is in `dist/`

- **`dist/notes`** is the app. It holds the views and the files of `public/`
  too (`404.html`, the digested files under `/assets/`, `up.html` and so on),
  so this one file is enough to put on a server. It is not statically linked,
  though: the machine that runs it must have the same OS and CPU as the one
  that built it, and the shared libraries the binary links. On Ubuntu 24.04
  they are `libsqlite3-0`, `libssl3t64` and `zlib1g`, and `libjemalloc2` when
  `spin.toml` has `allocator = "jemalloc"`. An app that sets a time zone also
  needs `tzdata`.
- **`dist/public/`** is a copy of `public/`, for a web server such as Caddy
  that serves the static files itself (part 6). When the app serves them, you
  can leave it out.
- **`dist/storage/`** and **`dist/tmp/`** are created empty, and the next build
  does not empty them.

The app serves an embedded file before one on the disk. So changing a file in
`dist/public/` after the build does not change what the app serves (it does
change what Caddy serves): change it in `public/` and build again. A file whose
name is not embedded is served from `public/` in the working directory.

A symlinked directory in `public/` is not embedded. The build prints
`skipped public/NAME: a symlink to a directory`. Its files can be served from
the disk only, so put `dist/public/` on the server with the binary. What a link
that leads out of `public/` points to is not served from the disk either.

To keep `public/` out of the binary, when it holds many large files for
instance, build with `cybertrain build --no-embed-public`. `dist/public/` is
then required.

On Linux, `cybertrain build --static` makes a `dist/notes` that needs none of
the shared libraries above: SQLite, OpenSSL, zlib and the C library are inside
it. It runs on any distribution, on the CPU of the machine that built it.
Where your machine is not of the server's system or CPU, a Mac for instance,
build with `cybertrain build --target=linux-x86_64` (`linux-arm64` for an arm64
server), and put `dist/notes-linux-x86_64` on the server as `notes`
([Building for another system](guide/how-it-works.md#building-for-another-system)).
Know the following before you use it (details:
[Static binaries](guide/how-it-works.md#static-binaries)):

- Updating the server's packages does not update the OpenSSL and SQLite inside
  the binary. Their security fixes reach the server only when you build again
  with a CyberTrain release that has the fixed versions, and deploy.
- CA certificates are still read from the server (`ca-certificates`), and time
  zones other than UTC still need `tzdata`.
- Image variants do not work, because the binary cannot load libvips.
- It is slower than an ordinary build where several threads allocate a lot of
  memory at once. A page of a small app is served nearly as fast, in less
  memory.
- It looks host names up only in `/etc/hosts` and the DNS servers of
  `/etc/resolv.conf`, and users only in `/etc/passwd`. Names from mDNS
  (`.local`) and users from LDAP are not found.
- It cannot be used with `allocator = "jemalloc"`.
- The first build downloads a C compiler and the libraries' sources and takes
  several minutes more. It also needs `perl` and `unzip`.

`./notes licenses` prints the licenses of the software in the binary. Include
them when you give the binary to others.

---

## Part 3: Prepare the server

From here on the work is on the server. Start logged in over SSH as a user
who can sudo.

### 3-1. DNS

In your domain's DNS, add an A record pointing `notes.example.com` at the
server's IP address (and AAAA if it has IPv6). Caddy needs it to get a
certificate in part 6, so do it first.

### 3-2. Packages and the firewall

```sh
sudo apt update && sudo apt -y upgrade
sudo apt install -y build-essential git curl libsqlite3-dev zlib1g-dev libssl-dev libjemalloc-dev sqlite3 ufw ruby-full ruby-dev

sudo ufw allow OpenSSH
sudo ufw allow 80,443/tcp
sudo ufw enable
```

The app itself listens on `127.0.0.1:3000` only, so port 3000 stays closed.

### 3-3. A user for the app

A dedicated user, `notes`, builds and runs the app. Its home directory,
`/srv/notes`, is where the app lives.

```sh
sudo useradd --system --create-home --home-dir /srv/notes --shell /bin/bash notes
sudo chmod 711 /srv/notes    # so Caddy can reach public/ (without listing what is inside)
```

### 3-4. Install cybertrain and Spinel as `notes`

```sh
sudo -iu notes
```

From here **to the end of part 3, work in the `notes` user's shell**. The
steps are those of 1-2 and 1-3: first the `cybertrain` command, then Spinel.
Ruby is there from `ruby-full` in 3-2 (3.2), so, as in 1-2, install the
`prism` gem too.

First install the `cybertrain` command into the `notes` user's home (the
deploy script uses `cybertrain build`). The executable lands in the gem
directory, so link it from `~/.local/bin` and put that on PATH.

```sh
gem install --user-install cybertrain -v X.Y.Z
gem install --user-install prism
mkdir -p ~/.local/bin
ln -sfn "$(ruby -e 'print Gem.user_dir')/bin/cybertrain" ~/.local/bin/cybertrain
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc
source ~/.bashrc
cybertrain version
```

Make `-v` the same version as the `ref` in the app's `spin.toml` (the tag
`vX.Y.Z`). The CLI and the framework `spin.lock` pins (`spin run gen` runs
that framework's own generator) are upgraded together: when their versions
differ, `cybertrain build` stops before it builds anything and says which two
versions it found
([Moving an app to a new release](guide/install.md#moving-an-app-to-a-new-release)).

Then, as the same `notes` user, install Spinel.

```sh
cybertrain setup
```

It does what 1-3 does and takes a few minutes, once (longer on a server with
fewer CPUs); `~` is now `/srv/notes`, so Spinel goes into
`/srv/notes/.cybertrain/spinel/SPINEL_TAG/`. The packages from 3-2 cover the
prerequisites; if it says something is missing, check with
`cybertrain doctor`.

### 3-5. A deploy key

Create a read-only deploy key so the server can read the app's private
repository (the framework needs no key: spin fetches `spin.lock`'s commit
from the public repository).

```sh
ssh-keygen -t ed25519 -N "" -C "deploy@notes.example.com" -f ~/.ssh/id_ed25519
cat ~/.ssh/id_ed25519.pub
```

Paste the printed public key into GitHub at `YOUR_GITHUB/notes` → Settings →
Deploy keys → Add deploy key (leave "Allow write access" unchecked). Check the
connection:

```sh
ssh -T git@github.com
```

The first time, it asks you to confirm the host key. Check that the
fingerprint it shows matches
[GitHub's published values](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints)
before answering `yes`. It is right when it says
`Hi YOUR_GITHUB/notes! You've successfully authenticated`.

### 3-6. Directories

```sh
mkdir -p ~/releases ~/shared ~/backups
chmod 700 ~/shared ~/backups
exit    # leave the notes user, back to the user who can sudo
```

- `~/releases/<timestamp>/` … one checkout per deploy (the built `dist/` is
  here too)
- `~/current` … a symbolic link to the release that runs
- `~/shared/` … what outlives releases (the SQLite database, uploaded files)

---

## Part 4: The secret and environment variables

Production settings are passed as environment variables.
`CYBERTRAIN_SECRET_KEY_BASE` is the secret the session cookie is encrypted
with; in production the app does not start without it. Keep it out of the repository,
in a file on the server only.

As the user who can sudo:

```sh
sudo install -d -m 750 -o root -g notes /etc/notes
SECRET="$(openssl rand -hex 32)"
sudo tee /etc/notes/notes.env > /dev/null <<EOF
CYBERTRAIN_ENV=production
CYBERTRAIN_SECRET_KEY_BASE=$SECRET
CYBERTRAIN_DATABASE=/srv/notes/shared/production.sqlite3
PORT=3000
CYBERTRAIN_TRUSTED_PROXY=1
SPINEL_GC_FULL_INTERVAL=8
EOF
unset SECRET
sudo chown root:notes /etc/notes/notes.env
sudo chmod 640 /etc/notes/notes.env
```

| Variable | Meaning |
| --- | --- |
| `CYBERTRAIN_ENV=production` | A binary from `cybertrain build` is in production mode by default, so this could be left out, but it is stated here. `development` starts it in development mode, file watching and rebuilding included |
| `CYBERTRAIN_SECRET_KEY_BASE` | **Required**. Changing it ends everyone's session |
| `CYBERTRAIN_DATABASE` | The database file. It goes in `shared/` so it outlives releases |
| `PORT` | The port to listen on. Keep it in step with Caddy's configuration |
| `CYBERTRAIN_TRUSTED_PROXY=1` | Caddy connects from 127.0.0.1 and names the visitor in `X-Forwarded-For`. With this the app takes `request.client_ip` from that header, so `rate_limit` (the sign-in limit `cybertrain generate authentication` writes) counts each visitor rather than Caddy, and `request.base_url` says https |
| `SPINEL_GC_FULL_INTERVAL=8` | Spinel's collector does a full collection every eighth time. Left to adapt, it falls to nearly every collection full under a web server's load; fixed at 8, a one-CPU server answers about 16% more requests a second at the same memory ([spinel-feedback.md](spinel-feedback.md), 5) |

Optionally, logs and error reports. To send every error report to a
collector that takes the envelope protocol (GlitchTip, or a Sentry-compatible
service), add the project's DSN to the same file, add
`require "cybertrain/telemetry"` to `bin/notes.rb`, and deploy (a
new app requires only `cybertrain/core`; with the DSN set and the line
missing, the app refuses to start and names the line).
`CYBERTRAIN_LOG_FORMAT=json` writes
one JSON object per log line, for a log collector; the journal reads either.

```sh
sudo tee -a /etc/notes/notes.env > /dev/null <<EOF
CYBERTRAIN_TELEMETRY_DSN=https://PUBLIC_KEY@errors.example.com/42
CYBERTRAIN_RELEASE=2026-11-14
EOF
```

`CYBERTRAIN_RELEASE` names the version each report comes from; the deploy
script could write the commit there instead. The variables, and what is
reported: [Error reporting](guide/logs-and-errors.md#error-reporting).

The `.env.example` that `cybertrain new` writes lists the other variables an
app reads, each commented out. One of them is required as soon as a model
declares `encrypts`: without `CYBERTRAIN_ENCRYPTION_KEY` such an app does not
start. Make the key on your development machine with `cybertrain secret --hex`
and add it to `/etc/notes/notes.env`; keep a copy, since the encrypted
columns cannot be read without it.

---

## Part 5: systemd and the deploy script

### 5-1. The systemd unit

Create `/etc/systemd/system/notes.service`.

```sh
sudo tee /etc/systemd/system/notes.service > /dev/null <<'EOF'
[Unit]
Description=notes (cybertrain)
After=network.target

[Service]
Type=simple
User=notes
Group=notes
WorkingDirectory=/srv/notes/current/dist
EnvironmentFile=/etc/notes/notes.env
ExecStart=/srv/notes/current/dist/notes
Restart=always
RestartSec=2
TimeoutStopSec=15

# only the database's directory is writable
NoNewPrivileges=true
ProtectSystem=strict
ReadWritePaths=/srv/notes/shared
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable notes
```

Do not start it yet (`/srv/notes/current` does not exist yet); the first
deploy starts it.

- `WorkingDirectory` matters. The server resolves `storage/` (where the
  database goes when `CYBERTRAIN_DATABASE` is not set) and `public/`, where it
  looks for a file the binary does not hold, **relative to the working
  directory**. The views are embedded in the binary, so they
  are not read from disk. Here `CYBERTRAIN_DATABASE` puts the database in
  `/srv/notes/shared/`, so that is the only place that needs to be writable
  (`ReadWritePaths`).
- An app with file uploads (`cybertrain generate attachment`) keeps them in
  `storage/uploads/` under the working directory, which here is inside the
  release: the service cannot write there, and every deploy starts a new
  one. Put them in `shared/` instead, with
  `c.upload_root = "/srv/notes/shared/uploads" if c.production?` in
  `config/app.rb`, and back that directory up with the database
  ("Backups"). The rehearsal of 2-6 also runs in production mode, so with
  this line it cannot store an upload on a machine that has no
  `/srv/notes/shared/`.
- Logs go to standard output, so journald collects them
  (`sudo journalctl -u notes`).
- It stops on SIGTERM: it stops accepting, finishes answering the requests in
  flight, then exits (10 seconds at most; `TimeoutStopSec=15` is longer than
  that).

### 5-2. Let the `notes` user restart the service, and nothing else

```sh
echo 'notes ALL=(root) NOPASSWD: /usr/bin/systemctl restart notes' | sudo tee /etc/sudoers.d/notes > /dev/null
sudo chmod 440 /etc/sudoers.d/notes
sudo visudo -c
```

### 5-3. The deploy script

Put the script in place as the `notes` user. Change the `REPO` line to your
repository.

```sh
sudo -iu notes
cat > ~/deploy.sh <<'EOF'
#!/usr/bin/env bash
# usage: ~/deploy.sh [branch, tag or commit]   (main if omitted)
set -euo pipefail

APP=notes
ROOT=/srv/notes
REPO=git@github.com:YOUR_GITHUB/notes.git
REF="${1:-main}"
KEEP=5   # how many releases to keep

export PATH="$HOME/.cybertrain/bin:$HOME/.local/bin:$PATH"
set -a; . /etc/notes/notes.env; set +a

release="$ROOT/releases/$(date +%Y%m%d%H%M%S)"

echo "==> Fetching $REF into $release"
git clone --quiet "$REPO" "$release"
cd "$release"
git checkout --quiet "$REF"

echo "==> Checking that gen/ is fresh"
SPIN_DEBUG=1 spin run gen -- --check

echo "==> Building (dist/notes with the views and public/ embedded, and dist/public/)"
cybertrain build

echo "==> Migrating"
dist/notes migrate

echo "==> Switching and restarting"
previous="$(readlink "$ROOT/current" || true)"   # where to go back to (empty the first time)
ln -sfn "$release" "$ROOT/current.new"
mv -T "$ROOT/current.new" "$ROOT/current"
sudo /usr/bin/systemctl restart "$APP"

echo "==> Waiting for the new release to answer (about 30 seconds)"
up=""
deadline=$((SECONDS + 30))   # 2 seconds per try, about 30 seconds in all (the last try can end a little past it)
while [ "$SECONDS" -lt "$deadline" ]; do
  if curl -fs --max-time 2 -o /dev/null "http://127.0.0.1:$PORT/up.html"; then up=1; break; fi
  sleep 1
done
if [ -z "$up" ]; then
  echo "==> The new release does not answer (as the user who can sudo: sudo journalctl -u $APP)"
  if [ -n "$previous" ]; then
    echo "==> Going back to the previous release: $previous"
    ln -sfn "$previous" "$ROOT/current.new"
    mv -T "$ROOT/current.new" "$ROOT/current"
    sudo /usr/bin/systemctl restart "$APP"
  fi
  exit 1
fi

echo "==> Removing old releases (keeping the newest $KEEP)"
ls -1d "$ROOT"/releases/* | sort -r | tail -n +$((KEEP + 1)) | xargs -r rm -rf

echo "==> Done: $(git rev-parse --short HEAD)"
EOF
chmod 700 ~/deploy.sh
```

`~/.cybertrain/bin` comes first on `PATH` because the `gen/` check calls
`spin` directly (`cybertrain build` finds Spinel by itself). `SPIN_DEBUG=1`
is the mode `cybertrain build` builds the generator in, so the generator is
compiled once. `~/.cybertrain/bin` holds links that `cybertrain setup` points at the current
release, so nothing needs changing when the Spinel release moves on.

If any step fails (`gen/` is stale, a compile error, a failed migration), the
script stops before switching `current`, and the running app keeps serving the
old release. Note, though, that migrations run while the old release is still
serving, and a migration that succeeded stays applied even if a later step
fails. Keep each migration compatible with the code already running (add a
column first, remove the old one in a later deploy).

`systemctl restart` succeeds even if the new binary exits right after starting
(the unit is `Type=simple`). So after switching and restarting, the script
waits about 30 seconds for `http://127.0.0.1:$PORT/up.html` to answer; if it
does not, the script points `current` back at the previous release, restarts
it and fails. To see why the new release did not start (an empty secret, a
port in use, ...), leave the `notes` shell and run `sudo journalctl -u notes`
as the user who can sudo (`notes` may only run `systemctl restart notes`).

- `public/up.html` is the static file `cybertrain new` writes (the same one
  Kamal health-checks), served by the app itself. If an app made by an older
  `cybertrain` lacks it, create it with `echo OK > public/up.html` and commit
  it.
- Migrations are not rolled back. Going back to the previous release works
  because, as above, migrations stay compatible with the old code.
- The first deploy has nothing to go back to: if it fails, fix the cause and
  run `~/deploy.sh` again.

### 5-4. The first deploy

Still as the `notes` user:

```sh
~/deploy.sh
```

The first time, the migration creates `/srv/notes/shared/production.sqlite3`.

```sh
exit    # back to the user who can sudo
systemctl status notes --no-pager
sudo journalctl -u notes -n 20 --no-pager
curl -sI http://127.0.0.1:3000/
```

If the log has `=> production environment` and
`* Listening on http://127.0.0.1:3000`, and curl gets `HTTP/1.1 200 OK`, the
app is running.

---

## Part 6: Serve it over HTTPS with Caddy

### 6-1. Install

Install it from Caddy's official apt repository, as
[Caddy's own instructions](https://caddyserver.com/docs/install#debian-ubuntu-raspbian)
say.

```sh
sudo apt install -y debian-keyring debian-archive-keyring apt-transport-https curl
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | sudo gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' | sudo tee /etc/apt/sources.list.d/caddy-stable.list
sudo chmod o+r /usr/share/keyrings/caddy-stable-archive-keyring.gpg
sudo chmod o+r /etc/apt/sources.list.d/caddy-stable.list
sudo apt update
sudo apt install -y caddy
```

### 6-2. The Caddyfile

Replace `/etc/caddy/Caddyfile` with this:

```sh
sudo tee /etc/caddy/Caddyfile > /dev/null <<'EOF'
notes.example.com {
	encode zstd gzip
	root * /srv/notes/current/dist/public

	# Caddy serves the files in public/ itself
	@static file
	handle @static {
		file_server
	}

	handle {
		reverse_proxy 127.0.0.1:3000
	}

	# when the app is down or restarting (a 502 and the like)
	handle_errors {
		rewrite * /500.html
		file_server
	}
}
EOF
caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
sudo systemctl reload caddy
```

In production the app itself answers its 404s and 500s with the `404.html`
and `500.html` embedded in the binary, so Caddy need not replace
them. Caddy's `handle_errors` is for when the app cannot be reached (while
it restarts, for instance).

On the first request Caddy gets a certificate from Let's Encrypt (DNS must
point at the server, and 80 and 443 must be open). Requests over HTTP are
redirected to HTTPS automatically.

### 6-3. Check

```sh
curl -sI https://notes.example.com/
```

`HTTP/2 200` means it is live. Open https://notes.example.com/ in a browser
and create, edit and delete a note. If something is wrong, look at
`sudo journalctl -u caddy -n 50 --no-pager`.

### 6-4. Hardening (optional)

Five changes you can make once the site works. Each one edits the Caddyfile's
site block (then `sudo systemctl reload caddy`) or `/etc/notes/notes.env`
(then `sudo systemctl restart notes`).

- **HTTPS only.** To pin the site to HTTPS, once you have checked it works,
  add `header Strict-Transport-Security "max-age=31536000"` to the
  Caddyfile's site block (the session cookie is `Secure` in production). The app can
  do it instead: `CYBERTRAIN_FORCE_SSL=1` in `/etc/notes/notes.env` sends
  HSTS and redirects http to https by `X-Forwarded-Proto`
  (`CYBERTRAIN_TRUSTED_PROXY=1`, from Part 4, is what makes the URLs the app
  builds say https). With `CYBERTRAIN_FORCE_SSL=1`, change the deploy script's
  check to `http://127.0.0.1:$PORT/up`: only the health path is exempt from
  the redirect, so `/up.html` over plain http is redirected and the check
  would no longer prove the app answered.
- **One host name.** `CYBERTRAIN_HOSTS=notes.example.com` refuses requests
  for any other `Host` with a 403. The loopback names (`localhost`, `127.0.0.1`, `[::1]`) stay
  accepted, so the deploy script's `curl http://127.0.0.1:...` still works.
- **Uploaded files on a hostname of their own.** With a second domain pointed
  at the server, `CYBERTRAIN_FILES_ORIGIN=https://files.example-usercontent.com`
  serves attached files from there by signed URLs, away from the site's
  cookies. Give that hostname a site block of its own holding only
  `reverse_proxy 127.0.0.1:3000`, without the lines that serve `public/`
  ([Files on an origin of their own](guide/attachments.md#files-on-an-origin-of-their-own)).
- **Security headers on static files.** The app adds
  `X-Content-Type-Options: nosniff`, `X-Frame-Options: SAMEORIGIN` and
  `Permissions-Policy` to every response (the app's responses, error
  responses and the `public/` files the `Static` middleware serves). But with
  the Caddyfile of 6-2, Caddy serves the files in `public/` itself, without
  going through the app, so those headers are missing there. To add them,
  put `header ?X-Content-Type-Options nosniff` and
  `header ?X-Frame-Options SAMEORIGIN` in the site block (`?` means "do not
  overwrite a value the app already set", so a page meant for embedding that
  changes the value in the app keeps it).
- **Caching of `/assets/`.** The same goes for the digested files in
  `public/assets/`: the app sends them with
  `Cache-Control: public, max-age=31536000, immutable`, Caddy with
  its own headers. A site block line such as
  `header /assets/* Cache-Control "public, max-age=31536000, immutable"` gives
  them the app's caching. Each release is a fresh clone, so its
  `public/assets/` holds that release's digests only. And the app does not
  serve a file through a symlink that leads out of `public/`: if you keep
  `public/assets/` in `shared/`, mount it there rather than linking it.

---

## Part 7: Day-to-day operation

### Deploying an update

Make the change locally, commit and push, then:

```sh
ssh YOUR_SERVER
sudo -iu notes /srv/notes/deploy.sh          # ships main
sudo -iu notes /srv/notes/deploy.sh v1.2     # a tag or a commit works too
```

The local workflow is the same as in development. After changing the schema,
the routes, or a controller's callbacks or instance variables, run
`SPIN_DEBUG=1 cybertrain spin run gen` and commit `gen/` with the change (forget it and
the deploy stops at `Checking that gen/ is fresh`).

During the restart (a few seconds) Caddy answers with 500.html.

### Reading the logs

```sh
sudo journalctl -u notes -f             # the app (two lines per request: Started / Completed)
sudo journalctl -u caddy -f             # Caddy
sudo journalctl -u notes | grep 3f2a9c1e-6c1d-4f0b-9a52-0d1e2f3a4b5c   # one request's lines, and its jobs'
```

Each line starts with the time in UTC and the level, then the request's id
in brackets (`2026-11-14T09:30:00.120Z INFO [3f2a9c1e-...] Started GET "/"
for 127.0.0.1`); the response carries the same id in its `X-Request-Id`
header, and a job the request queued logs it after its own tag, so one grep
finds everything a request caused.

The client IP in the request log is always `127.0.0.1` (Caddy). If you need
the real client IP, add `log` to the Caddyfile's site block and use Caddy's
access log.

### Rolling back

As the `notes` user, find the release to go back to.

```sh
sudo -iu notes
ls -1 ~/releases                                         # the releases still kept
```

If **no migrations were added** after the release you are going back to,
switch and restart:

```sh
ln -sfn ~/releases/20260926120000 ~/current.new && mv -T ~/current.new ~/current
sudo /usr/bin/systemctl restart notes
```

**If migrations were added**, roll the database back **before** switching,
from the release running now (the newer one): the older release does not
know the newer migrations. Stop the app first, so that no request meets a
schema halfway back (Caddy answers with 500.html meanwhile). Leave the
`notes` shell and, as the user who can sudo:

```sh
sudo systemctl stop notes
sudo -iu notes
cd ~/current                                  # the release running now (the newer one)
set -a; . /etc/notes/notes.env; set +a
dist/notes db status                          # see which migrations are applied
dist/notes db rollback 1                      # how many to roll back
dist/notes db status                          # check that they are rolled back
ln -sfn ~/releases/20260926120000 ~/current.new && mv -T ~/current.new ~/current
exit                                          # back to the user who can sudo
sudo systemctl start notes
```

### Backups

SQLite runs in WAL mode, so do not `cp` the database file: use `sqlite3`'s
`.backup` (it takes a consistent copy without stopping the app). Add a daily
backup at 3:15, and the deletion of backups older than 14 days, to the
`notes` user's crontab.

```sh
sudo -iu notes
crontab -e
```

```cron
15 3 * * * sqlite3 /srv/notes/shared/production.sqlite3 ".backup '/srv/notes/backups/production-$(date +\%F).sqlite3'" && find /srv/notes/backups -name 'production-*.sqlite3' -mtime +14 -delete
```

In case the server is lost, also copy `/srv/notes/backups/` somewhere else
regularly (another server, or object storage). Uploaded files
(`/srv/notes/shared/uploads/`, 5-1) are not in the database: copy that
directory along with the backups.

Instead of `sqlite3`, the app's binary can take the backup itself (an app
made with a framework that has `db backup`;
[Operations](guide/background-and-operations.md#operations-backups-vacuum-health-check)):
`CYBERTRAIN_DATABASE=/srv/notes/shared/production.sqlite3 /srv/notes/current/dist/notes db backup /srv/notes/backups/ --keep 14`
writes `notes-<UTC date and time>.sqlite3` with mode 0600 through a
temporary file and keeps the newest 14 files of that shape. It can replace
the `sqlite3 ... && find ...` pair in the crontab. After deleting many rows,
`notes db vacuum` with the same variable gives the free space back to the
disk (it rewrites the whole file, so run it at a quiet hour).

To restore:

```sh
sudo systemctl stop notes
sudo -u notes cp /srv/notes/backups/production-2026-09-26.sqlite3 /srv/notes/shared/production.sqlite3
sudo -u notes rm -f /srv/notes/shared/production.sqlite3-wal /srv/notes/shared/production.sqlite3-shm
sudo systemctl start notes
```

### Upgrading the framework

This section is the order of an upgrade on this tutorial's server. The whole
procedure, the same for every release (regenerating, running the generators
again, the tests), the steps for doing the edits by hand, and what each
release asks of an app are in [the upgrading guide](guide/upgrading.md).

Locally, install the new release's CLI and let it move the app:

```sh
gem install cybertrain -v X.Y.Z   # the new release's command
cybertrain update         # edits spin.toml, spin.lock, the Dockerfile and the CI workflow, relocks, runs the tests
cybertrain server         # check that it works
git add -A && git commit -m "Update cybertrain"
git push
```

`cybertrain update` points the `ref` in `spin.toml` at the new tag
(`"vX.Y.Z"`), removes the framework's tables from `spin.lock` and relocks
(`spin lock` alone keeps the commit it has locked), then runs the tests as
`cybertrain test --compiled` does, which generates first: the generated code may
change with the framework. Then, on the server, as the `notes` user,
install the same version of the CLI:
`gem install --user-install cybertrain -v X.Y.Z`. The deploy stops when the
two differ (3-4).

Then deploy as usual. If the Spinel release the new `cybertrain` pins
(`Cybertrain::SPINEL_TAG`; the same as `SPINEL_TAG` in that tag's
[`.github/workflows/ci.yml`](https://github.com/saeki-mototsune/cybertrain/blob/main/.github/workflows/ci.yml))
has moved on, reinstall with `cybertrain setup` before the commands above. The
new release goes into `~/.cybertrain/spinel/<release>/` and the old one stays.
The links in `~/.cybertrain/bin` are pointed at the new release, so the PATH
lines (1-3, 5-3) stay as they are. On the server, run `cybertrain setup` as
the `notes` user after the `gem install` (3-4), and the deploy does not have
to wait for the build.

Upgrading from a 0.4 or a 0.5 release also rewrites the database's datetimes
once: 0.4 stored `2026-10-05T09:00:00Z` and 0.5 stored a whole second as
`2026-10-05 09:00:00.000000`, where later releases store Rails' format,
`2026-10-05 09:00:00` (six fraction digits only when the fraction is not
zero), and a column that mixes the forms neither sorts nor compares by time
([the models guide](guide/models.md#datetimes-and-db-normalize)). For that one
deploy, add two lines after `dist/notes migrate` in `~/deploy.sh`:

```sh
echo "==> Rewriting old datetimes"
dist/notes db normalize
```

and stop the app first, so the old release writes nothing in between (as the
user who can sudo, `sudo systemctl stop notes`; the deploy's restart starts
the new release). `db normalize` prints one line per datetime column and is
safe to run twice. It exits 1 when a table it cannot rewrite (a `WITHOUT
ROWID` table, or one with a column named `_rowid_`) still holds old values,
which stops the deploy before the switch. The app stays stopped until then:
update those rows by hand and deploy again, or bring the old release back
with `sudo systemctl start notes` in the meantime. The tables it could
rewrite are already rewritten by then: a 0.5 release reads those rows, but
its own whole-second comparisons miss them until the upgrade is deployed
([From 0.5 to 0.6](guide/upgrading.md#from-05-to-06)); restore the backup
taken before the deploy if they have to work meanwhile. It also exits 1 before
reading anything when the server's SQLite is older than 3.37.0
(`sqlite3 --version`). Afterwards the two lines
can stay; they find nothing to rewrite.

### Changing the secret

Change `CYBERTRAIN_SECRET_KEY_BASE` in `/etc/notes/notes.env` to a new value
(`openssl rand -hex 32`) and `sudo systemctl restart notes`. Everyone's
session and flash are gone, and forms left open get a CSRF error.

---

## Part 8: Deploying with Kamal

Shipping the app as a Docker image with [Kamal 2](https://kamal-deploy.org),
instead of parts 3 to 6, has its own page:
[deploy-kamal.md](deploy-kamal.md). It covers the files `cybertrain new`
writes for it, editing `config/deploy.yml`, the secrets, the first deploy and
day-to-day operation.

## Part 9: More processes (optional)

A first deploy needs none of this. It is for a server with more than one CPU,
and for an app whose jobs or WebSocket subscriptions should run outside the
web process. The units below extend the systemd setup of parts 3 to 6; for
Kamal the same roles are in [deploy-kamal.md](deploy-kamal.md), 8-2.

### Running several processes

On a server with more than one CPU, several processes can share the port. With
`CYBERTRAIN_REUSE_PORT=1` each one listens with `SO_REUSEPORT` and the Linux
kernel splits the connections between them. The binary does not start
children as a parent would: systemd runs independent processes. On `examples/blog`'s
article page one process gave about 9,100 req/s, two about 16,000 and four about
27,600 (Linux arm64, wrk with 32 connections; D35 in `docs/design.md`).

`notes.service` stays as it is and keeps the scheduled tasks and jobs; the extra
processes come from a template unit, `notes@.service`. `CYBERTRAIN_WORKER=0`
goes in the template only (in `notes.env` it would reach every process and
leave no worker).

```sh
echo 'CYBERTRAIN_REUSE_PORT=1' | sudo tee -a /etc/notes/notes.env > /dev/null
sudo sed -e 's/^After=.*/&\nPartOf=notes.service/' \
  -e 's/^ExecStart=/Environment=CYBERTRAIN_WORKER=0\n&/' \
  /etc/systemd/system/notes.service | sudo tee /etc/systemd/system/notes@.service > /dev/null
sudo systemctl daemon-reload
sudo systemctl restart notes
sudo systemctl enable --now notes@2 notes@3
```

`PartOf=notes.service` makes `systemctl restart notes` restart `notes@2` and
`notes@3` too, so the sudo rule from 5-2 works unchanged. `systemctl stop notes`
stops them as well, but `systemctl start notes` does not start them: in the
procedures under "Rolling back" and "Backups", run
`sudo systemctl start notes@2 notes@3` after `sudo systemctl start notes`.

The deploy script needs one change. When a background service fails its check
before boot, `notes` exits before it binds the port, but `notes@2` skips that
check and answers `/up.html`, so the deploy would succeed with no worker. So
check the state of `notes` as well as the page (`sleep 3` outlasts
`RestartSec=2`, and `is-active` needs no sudo):

```sh
  if curl -fs --max-time 2 -o /dev/null "http://127.0.0.1:$PORT/up.html" \
     && sleep 3 && systemctl is-active --quiet "$APP"; then up=1; break; fi
```

What to keep in mind:

- **Only Linux balances.** macOS binds but does not distribute. The split is per
  connection, so a keep-alive connection Caddy holds stays on one process.
- **`CYBERTRAIN_WORKER=0` where you want HTTP only.** Without it every
  process starts job threads and the `Background` services (WebSocket
  subscriptions and the like), which is safe: each job runs in one process,
  and scheduled tasks and each feed run in one process at a time, the holder
  of its `cybertrain_leases` lease, while the others wait. Set it on the
  processes that should spend no thread on jobs.
- **`rate_limit` counts are shared.** They are kept in the database
  (`Cybertrain::Cache`), so every process counts together and the sign-in
  limit `cybertrain generate authentication` writes (`rate_limit to: 10`)
  stays 10 per address however many processes run; a restart keeps the
  counts. Only a limit declared with `store: :memory` counts per process: with
  N processes it is effectively N times looser, each process opens its own
  window for each address, and a restart clears its counts.
- **An `--invite-only` first run needs one process.** Each process makes its own
  setup token at start, so `/setup` answers 404 on the others. Create the first
  user before adding processes, or with `./notes user EMAIL`.
- **POST does not scale.** SQLite has one writer; only reads go up.
- **Leave `SPINEL_WORKERS` at 1.** Add processes instead.
- **A leftover process gets no bind error.** A second process joining the port
  is the feature, so one you forgot keeps taking traffic with its old code. When
  you reduce the count, stop it with `sudo systemctl disable --now notes@3` and
  check with `systemctl list-units 'notes*' --no-pager`. A process without
  `CYBERTRAIN_REUSE_PORT` cannot share the port: it still fails to boot with
  "already in use".
- Development ignores the setting, with one warning: there every change
  replaces the server process (`cybertrain server` starts a new child on the
  socket it keeps; the `--spinel` loop re-execs itself), and a second process
  on the port would answer with stale code.
- `CYBERTRAIN_HOST` may be an IPv6 address, or a hostname with one address. A
  host that does not resolve, an address this machine does not have, or a name
  with several addresses stops the boot with a message naming `reuse_port`.
  `localhost` usually has both `127.0.0.1` and `::1`, so use one of those
  instead; otherwise a process without the setting could boot on the address
  left over.

To run the same binary once per customer, each with its own database and
started only when a request comes, see [One process per
customer](guide/scaling.md#one-process-per-customer).

### Splitting the roles (`worker` and `feeds`)

The one binary runs in three roles. `./notes` (`server`) serves HTTP and, unless
`CYBERTRAIN_WORKER=0`, also runs the jobs, the scheduled tasks and the
WebSocket subscriptions. `./notes worker` opens no port and runs only the jobs
(on `job_threads` threads: 3 by default, `CYBERTRAIN_JOB_THREADS`) and the
scheduled tasks. `./notes feeds [NAME...]` runs only the WebSocket
subscriptions (only the named ones when you list names).

The `worker` role and the `jobs` command need the jobs subsystem
(`require "cybertrain/jobs"` in `bin/notes.rb` and `bin/db.rb`;
`cybertrain generate job` and `generate authentication` add it), and the
`feeds` role needs `require "cybertrain/feeds"`
([Subsystems](guide/how-it-works.md#subsystems)). A new app requires only the
core, and this tutorial's `notes` is such an app. Without the line the binary
prints `the worker role needs require "cybertrain/jobs" in bin/notes.rb` and
exits 1, which `Restart=always` repeats for ever: add the unit below only to
an app that has jobs.

To take the jobs out of the web process, add a second unit shaped like
`notes.service`:

```sh
sudo tee /etc/systemd/system/notes-worker.service > /dev/null <<'EOF'
[Unit]
Description=notes worker (cybertrain)
After=network.target

[Service]
Type=simple
User=notes
Group=notes
WorkingDirectory=/srv/notes/current/dist
EnvironmentFile=/etc/notes/notes.env
ExecStart=/srv/notes/current/dist/notes worker
Restart=always
RestartSec=2
TimeoutStopSec=15

# only the database's directory is writable
NoNewPrivileges=true
ProtectSystem=strict
ReadWritePaths=/srv/notes/shared
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable --now notes-worker
```

- Several processes can share the database. Only the one that holds the
  lease (the `cybertrain_leases` table) runs the scheduled tasks; every
  process writes heartbeats for its jobs, and the jobs of a process that
  stopped are picked up by another after 5 minutes (`job_heartbeat_stale`).
- To keep jobs out of the web process, `sudo systemctl edit notes` and add
  `Environment=CYBERTRAIN_WORKER=0` under `[Service]`.
- On stop (SIGTERM) it waits up to 10 seconds (`job_drain_timeout`) for the
  running jobs, then exits. A job that did not finish is run again by the next
  process once its heartbeat is stale.
- Jobs run at least once (a stopped process's jobs are run again), so write
  handlers that do no harm when they run twice.
- Add `notes-worker` to the restart in the deploy script (5-3), and a line of
  the same shape to the sudoers file of 5-2.
- When you upgrade from a cybertrain without heartbeats, stop every old
  process (`notes` and `notes-worker`) before starting the first new one. An
  old worker writes no heartbeat, so a new worker's recovery would put its
  running job back in the queue and run it twice.
- For one process per subscription, make a `notes-feeds@.service` whose
  `ExecStart` is `/srv/notes/current/dist/notes feeds %i` and start it by the
  subscription's name, as in `sudo systemctl enable --now notes-feeds@trades`
  (and set `CYBERTRAIN_WORKER=0` on the web side, so that it does not open
  the same subscriptions too). Keep `Restart=always` in that unit: a feeds
  process restarts a feed whose thread died, but when one feed keeps dying
  (10 restarts within 600 seconds, `CYBERTRAIN_FEED_RESTART_LIMIT` and
  `CYBERTRAIN_FEED_RESTART_WINDOW`) it logs a `FATAL` line and exits with
  status 1, so that systemd starts a fresh one.
- With feeds in their own process, the web process's `/up` still watches
  them: each feeds process writes its feeds' status into the database every
  10 seconds, and `/up` answers `503 feed stale` when a feed or its process
  has been silent for 180 seconds (`CYBERTRAIN_HEALTH_FEED_STALE`). The deploy
  script's check polls `/up.html`, so this does not stop a deploy; a monitor
  pointed at `/up` sees it. A feed a release removed or renamed no longer
  counts, and a feeds process stopped cleanly (`systemctl stop`) deletes its
  rows; one that crashed leaves them, and they go stale.
  `CYBERTRAIN_HEALTH_FEEDS=0` in `/etc/notes/notes.env` turns that part of
  the check off.

### Jobs and feeds from the shell

The binary also carries the commands to look at the job queue and the feeds,
on the configured database (they start no thread, so run them beside the
running service):

```sh
sudo -iu notes
cd ~/current
set -a; . /etc/notes/notes.env; set +a
dist/notes jobs list                          # failed jobs, newest first
dist/notes jobs retry 42                      # or: retry --all, discard 42, delete 42
dist/notes jobs prune --before 30             # failed and discarded jobs older than 30 days
dist/notes feeds status                       # each feed's last reported status
```

- `jobs list [STATE]` shows the `failed` rows by default, or the `queued`,
  `running`, `done` or `discarded` ones, the newest 1000 at most (it says
  how many there are when there are more); `retry` queues a failed or
  discarded job again with its attempts reset, `discard` and `delete` act on
  one row, and `prune` deletes failed and discarded rows older than 7 days
  (or `--before DAYS`). An app that mounts the jobs page
  (`jobs_page` in `config/routes.rb`) does the same from the browser.
- A mail sent with `deliver_later` is not retried when the SMTP settings are
  wrong: it is failed without a `CYBERTRAIN_SMTP_HOST`, and discarded after a
  refused login. After fixing `/etc/notes/notes.env`, look at `jobs list
  failed` and `jobs list discarded`, and `jobs retry` the mail jobs.
- `feeds status` prints each feed's last reported status: connected or not,
  the process, how long ago it last received something, its restarts and
  how old the row is.

## Troubleshooting

| Symptom | Cause and fix |
| --- | --- |
| `CYBERTRAIN_SECRET_KEY_BASE is not set` in the startup log | `/etc/notes/notes.env` is missing, unreadable or the value is empty. Check the `EnvironmentFile=` path, and that the file is owned by `root:notes` with mode `640` |
| `=> development environment` or `Watching app/...` in the startup log | `CYBERTRAIN_ENV` in `/etc/notes/notes.env` is `development`. In that mode it reads `app/views/` from disk and tries to rebuild with `spin`, so always fix this |
| It does not start, with `status=203/EXEC` | `/srv/notes/current/dist/notes` does not exist. Check that `~/deploy.sh` ran to the end |
| `error: views are not embedded in this binary` in the startup log | A binary built without embedded views (such as `build/bin/notes` from `spin build notes`) is running in production mode. Use the `dist/notes` that `cybertrain build` makes |
| A 500, with `Missing template ...` in the log | A template that was not in `app/views/` at build time. Run `cybertrain build` again |
| `attempt to write a readonly database` / `unable to open database file` | The database path is outside `ReadWritePaths=`, or `/srv/notes/shared` is not owned by `notes` |
| The deploy stops at `stale: gen/...` | You forgot to run `SPIN_DEBUG=1 cybertrain spin run gen` locally and commit `gen/` |
| The deploy stops with `this application's framework is cybertrain X.Y.Z (spin.lock), but this cybertrain command is A.B.C` | The `notes` user's CLI is not the release the app is on. Install the one the message names, `gem install --user-install cybertrain -v X.Y.Z` (3-4), then run `cybertrain setup` |
| The deploy ends with `The new release does not answer` | The new release did not answer `/up.html` within about 30 seconds (the script has gone back to the previous release). Look at `sudo journalctl -u notes -n 50` for why. If it did start but does not answer, the app has no `public/up.html` (5-3) |
| `spin: command not found` (while deploying) | Spinel is not installed for the `notes` user (`cybertrain setup` in 3-4), or `~/deploy.sh`'s `PATH` lacks `~/.cybertrain/bin` (5-3) |
| `cybertrain: command not found` (while deploying) | The cybertrain CLI is not installed for the `notes` user (`gem install --user-install cybertrain -v X.Y.Z` in 3-4) |
| `git clone` fails with `Permission denied (publickey)` | The deploy key is not registered, or another user's key is in use (run 3-5 as the `notes` user) |
| The browser keeps showing 500.html | The app is down. Look at `sudo journalctl -u notes -n 50` |
| No certificate | Check that DNS points at the server and 80 and 443 are open. Look at `sudo journalctl -u caddy` |
| Static files get 403 / 404 | Check the permissions on `/srv/notes` (`chmod 711`), and that the file is in `dist/public/` (`cybertrain build` copies it from `public/`). If the app serves them, without Caddy, and answers 404, check that the file was in `public/` when you built, and that the build printed no `skipped public/...` line for it (2-8) |
| Form submissions get 403 `Invalid authenticity token`, or the flash does not show | The site is open over HTTP. The production session cookie is `Secure`, so it only travels over HTTPS. Open it with `https://` (if you really must run it over HTTP, set `c.session_secure = false` in `config/app.rb`) |

## cybertrain's current limits (what to keep in mind in production)

- **This tutorial's database is SQLite.** It is meant to run on one server; it
  cannot be scaled out (for more processes on that server, see part 9).
  cybertrain also runs on MySQL 8.0, chosen when the app is built
  ([MySQL](guide/configuration.md#mysql)), which several servers can
  share.
- **Connections fail for a few seconds during a restart (a deploy).** On
  SIGTERM the server stops accepting new connections and finishes answering
  the requests in flight before it exits, but connections that arrive before
  the new process listens are refused (Caddy answers 502). It waits at most
  10 seconds for requests in flight; a request that takes longer is cut off
  there.
- A scaffold has no sign-in: anyone who reaches the site can write. Before
  going public, add the package cybertrain-authentication and run its
  `cybertrain generate authentication`
  ([Authentication](guide/authentication.md#generating-it)), or decide who
  should be able to write.
- The views and the files of `public/` are embedded into the binary at build
  time. Even a change to them alone needs a deploy (a rebuild and a restart)
  to reach production.
