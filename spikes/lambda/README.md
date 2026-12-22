# Spike: the example blog on AWS Lambda through the Lambda Web Adapter

Throwaway files for measuring cold start and request times of an unchanged
CyberTrain binary on Lambda (design: project thread of 2026-12-21). Run once
on 2026-12-21; the results are at the end.

```sh
# from the repository root; needs Docker
cp spikes/lambda/Dockerfile.dockerignore Dockerfile.dockerignore   # or pass it your own way
docker build -f spikes/lambda/Dockerfile -o spikes/lambda/out .
cd spikes/lambda
sam deploy --guided --parameter-overrides SecretKeyBase=$(openssl rand -hex 32)
```

- `Dockerfile` builds `examples/blog` on Amazon Linux 2023 (the glibc of
  `provided.al2023`) and writes `out/lambda.zip`: the binary, `public/`, the
  shared libraries it links, a migrated SQLite file and `run.sh`.
- `run.sh` is the function's handler; the adapter layer starts it and
  forwards each invocation to port 8080. The database is copied to `/tmp`,
  so its rows last only as long as the execution environment (demo only).
- `template.yaml` is the SAM template: one arm64 function (build on an
  arm64 machine, or change both lines to x86_64), a Function URL that takes only signed requests (`AWS_IAM`), at most two concurrent executions, the
  adapter layer, `CYBERTRAIN_WORKER=0`. The measured run created the same
  function with `aws lambda create-function` and an `AWS_IAM` Function URL
  instead; the template itself has not been deployed.

## Results (2026-12-21, ap-northeast-1, arm64, 512 MB)

The binary ran unchanged. Built on an Apple Silicon Mac in 493 s (Spinel
175 s, `cybertrain build` 273 s); the zip is 10.2 MB.

| | |
| --- | --- |
| Cold start, Init Duration (5 runs) | 194-244 ms |
| First `GET /articles` of a new environment | 87-104 ms |
| Billed for a cold request | 299-340 ms |
| Warm `GET /articles` (20 runs) | median 2.9 ms (2.5-4.3) |
| Max memory used | 52-55 MB |
| First request after 3 idle minutes | 200, 14.2 ms, same environment, no error |
| 128 MB | works; cold request 502 ms, warm 3-34 ms |

- `provided.al2023` has libssl, libcrypto, libz and libsqlite3: a package
  without `lib/` (7.3 MB) started as it was, so the Dockerfile's copy of
  them is not needed.
- Not tried: a request that writes, MySQL across a freeze, a container
  image, x86_64.
- For the real feature: a production boot without users logs
  `/setup?token=...` (it stays in CloudWatch Logs); the request log's
  client address is 127.0.0.1 behind the adapter; `/setup` takes only a
  direct loopback request, so the first user cannot be made through the
  Function URL; the banner prints "Use Ctrl-C to stop".
