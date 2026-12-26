# syntax=docker/dockerfile:1
# Spike: the example blog as an AWS Lambda zip package (provided.al2023),
# served through the AWS Lambda Web Adapter layer. Built on Amazon Linux
# 2023 so the binary links the glibc Lambda's runtime has. Throwaway: see
# README.md beside this file.
#
#   docker build -f spikes/lambda/Dockerfile -o spikes/lambda/out .   # from the repository root
#
# The build context is the repository root, as for examples/blog/Dockerfile
# (use its Dockerfile.dockerignore: build.sh copies it into place).

FROM scratch AS cli-src
COPY cybertrain.gemspec README.md /src/
COPY exe/cybertrain /src/exe/
COPY cybertrain/version.rb cybertrain/app_name.rb cybertrain/shell.rb cybertrain/spin_stamp.rb cybertrain/ident.rb cybertrain/feature_catalog.rb cybertrain/cli.rb cybertrain/crypto.rb cybertrain/test_files.rb cybertrain/licenses.rb cybertrain/static_parts.rb /src/cybertrain/
COPY cybertrain/test/args.rb /src/cybertrain/test/
COPY cybertrain/cli/ /src/cybertrain/cli/
COPY cybertrain/generator/inflector.rb /src/cybertrain/generator/
COPY cybertrain/generator/dialect.rb /src/cybertrain/generator/

FROM public.ecr.aws/amazonlinux/amazonlinux:2023 AS build
RUN dnf install -y gcc gcc-c++ make git tar gzip zip findutils which ca-certificates \
      ruby ruby-devel sqlite-devel zlib-devel openssl-devel && \
    dnf clean all && \
    gem install --no-document prism -v 1.9.0

WORKDIR /src
COPY --from=cli-src /src/ /src/
RUN ruby -I/src exe/cybertrain setup

COPY cybertrain.gemspec cybertrain.rb spin.toml README.md /src/
COPY exe/ /src/exe/
COPY cybertrain/ /src/cybertrain/
COPY examples/blog/ /src/examples/blog/
WORKDIR /src/examples/blog
RUN ruby -I/src /src/exe/cybertrain build

# The package: dist/ (binary + public/), a migrated SQLite file to copy to
# /tmp at start (demo data only: /tmp is lost with the execution
# environment), the shared libraries provided.al2023 may lack, run.sh.
COPY spikes/lambda/run.sh /pkg/run.sh
RUN cp -a dist/. /pkg/ && chmod 755 /pkg/run.sh /pkg/blog && \
    mkdir -p /pkg/lib /pkg/seed && \
    ldd /pkg/blog | tee /pkg/ldd.txt && \
    for l in libsqlite3 libssl libcrypto libz; do \
      p="$(ldd /pkg/blog | awk -v l="$l" '$1 ~ "^"l"\\." { print $3 }')"; \
      [ -n "$p" ] && cp -L "$p" /pkg/lib/; \
    done && \
    cd /pkg && CYBERTRAIN_ENV=production CYBERTRAIN_SECRET_KEY_BASE=$(printf '0%.0s' $(seq 64)) \
      CYBERTRAIN_DATABASE=/pkg/seed/blog.sqlite3 ./blog migrate && \
    rm -f /pkg/seed/*-wal /pkg/seed/*-shm && \
    zip -qr /lambda.zip . && ls -l /lambda.zip

FROM scratch
COPY --from=build /lambda.zip /lambda.zip
COPY --from=build /pkg/ldd.txt /ldd.txt
