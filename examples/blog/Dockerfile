# syntax=docker/dockerfile:1
# The production image of the example blog, for `kamal deploy`
# (config/deploy.yml). An app made by `cybertrain new` gets a Dockerfile that
# installs the released gem and fetches the framework by its git tag; this
# one builds against the framework in this checkout instead, as spin.toml's
# `path = "../.."` does, so the build context is the repository root:
#
#   docker build -f examples/blog/Dockerfile -t blog .     # from the repository root
#   docker run --rm -p 127.0.0.1:3000:3000 -e CYBERTRAIN_SECRET_KEY_BASE=$(openssl rand -hex 32) \
#     -v blog_storage:/app/storage blog
#
# Dockerfile.dockerignore, beside this file, decides what of the repository
# is sent.

ARG UBUNTU_VERSION=24.04

# ---- cli-src: the CLI alone, for the `cybertrain setup` layer ------------
# Exactly the files cybertrain.gemspec packages (the CLI loads nothing
# else; script/gate checks both), as playground/Dockerfile's stage of the
# same name: a change to the rest of the framework then keeps the Spinel
# layer below cached. A file added to spec.files must be added here too
# (script/gate fails otherwise).
FROM scratch AS cli-src
COPY cybertrain.gemspec README.md /src/
COPY exe/cybertrain /src/exe/
COPY cybertrain/version.rb cybertrain/app_name.rb cybertrain/shell.rb cybertrain/spin_stamp.rb cybertrain/ident.rb cybertrain/feature_catalog.rb cybertrain/cli.rb cybertrain/crypto.rb cybertrain/test_files.rb cybertrain/licenses.rb cybertrain/static_parts.rb /src/cybertrain/
COPY cybertrain/test/args.rb /src/cybertrain/test/
COPY cybertrain/cli/ /src/cybertrain/cli/
COPY cybertrain/generator/association_options.rb /src/cybertrain/generator/
COPY cybertrain/generator/inflector.rb /src/cybertrain/generator/
COPY cybertrain/generator/dialect.rb /src/cybertrain/generator/
COPY cybertrain/generator/route_files.rb /src/cybertrain/generator/
COPY cybertrain/generator/locale_yaml.rb /src/cybertrain/generator/
COPY cybertrain/generator/recurring_emitter.rb /src/cybertrain/generator/
COPY cybertrain/generator/recurring_schedule.rb /src/cybertrain/generator/
COPY cybertrain/generator/recurring_tasks.rb /src/cybertrain/generator/
COPY cybertrain/generator/source_text.rb /src/cybertrain/generator/
COPY cybertrain/route_pattern.rb /src/cybertrain/
COPY cybertrain/cron.rb /src/cybertrain/
COPY cybertrain/time_zone.rb /src/cybertrain/
COPY cybertrain/template/ast.rb cybertrain/template/control_flow.rb cybertrain/template/expr_lexer.rb cybertrain/template/expr_literals.rb cybertrain/template/expr_parser.rb cybertrain/template/lexer.rb cybertrain/template/local_names.rb cybertrain/template/parser.rb cybertrain/template/statements.rb /src/cybertrain/template/

# ---- build: Spinel, then `cybertrain build` -> examples/blog/dist --------
FROM docker.io/library/ubuntu:$UBUNTU_VERSION AS build

# ruby-dev and the prism gem: Spinel's build runs a Ruby generator that
# requires prism, which 24.04's Ruby 3.2 does not bundle (1.9.0 is
# PRISM_VERSION in Spinel's Makefile at Cybertrain::SPINEL_TAG).
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y build-essential git curl ca-certificates \
      ruby ruby-dev libsqlite3-dev zlib1g-dev libjemalloc-dev libssl-dev && \
    rm -rf /var/lib/apt/lists/* && \
    gem install --no-document prism -v 1.9.0

# The CLI runs from the checkout (ruby -I/src exe/cybertrain), as CONTRIBUTING.md
# does. `cybertrain setup` builds the Spinel release the checkout pins (a few
# minutes); its layer is rebuilt only when a file of the CLI (cli-src above)
# changes, the pin in cybertrain/version.rb among them. The rest of the
# framework and the app come after it, with the app's own spin.lock: spin
# reads no other, and it pins the packages of the framework at the commits
# the framework's does (script/gate compares them).
WORKDIR /src
COPY --from=cli-src /src/ /src/
RUN ruby -I/src exe/cybertrain setup

COPY cybertrain.gemspec cybertrain.rb spin.toml README.md /src/
COPY exe/ /src/exe/
COPY cybertrain/ /src/cybertrain/
COPY examples/blog/ /src/examples/blog/
WORKDIR /src/examples/blog
RUN ruby -I/src /src/exe/cybertrain build

# ---- runtime: dist/ (the binary) and the libraries it links -------------
FROM docker.io/library/ubuntu:$UBUNTU_VERSION

# tzdata: Cybertrain::TimeZone reads a configured time zone
# (c.time_zone, CYBERTRAIN_TIME_ZONE) from /usr/share/zoneinfo, and
# boot stops on a zone it cannot find. DEBIAN_FRONTEND keeps its
# install from asking for a region.
RUN apt-get update -qq && \
    DEBIAN_FRONTEND=noninteractive apt-get install --no-install-recommends -y \
      libsqlite3-0 zlib1g libjemalloc2 libssl3t64 tzdata && \
    rm -rf /var/lib/apt/lists/*

RUN useradd --system --create-home --shell /bin/bash app

WORKDIR /app
COPY --from=build --chown=app:app /src/examples/blog/dist/ /app/

# storage/ holds the SQLite database (storage/production.sqlite3); mount
# a volume there so it outlives the container.
USER app
# SPINEL_GC_FULL_INTERVAL=8: a full collection every eighth one. Left to
# adapt, Spinel's cadence falls to nearly every collection full under a
# server's request garbage; fixed at 8 it serves about 16% more requests
# a second on one CPU at the same memory (docs/spinel-feedback.md, 5).
ENV CYBERTRAIN_ENV=production \
    CYBERTRAIN_HOST=0.0.0.0 \
    PORT=3000 \
    SPINEL_GC_FULL_INTERVAL=8
EXPOSE 3000

# Apply pending migrations, then serve. exec hands SIGTERM to the server,
# which finishes the requests in flight before it exits.
CMD ["sh", "-c", "./blog migrate && exec ./blog"]
