# Spike: the example blog on AWS Lambda through the Lambda Web Adapter

Throwaway files for measuring cold start and request times of an unchanged
CyberTrain binary on Lambda (design: project thread of 2026-12-21). Not yet
built or deployed: the first run is still to come.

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
- `template.yaml` is the SAM template: one x86_64 function, a Function URL,
  the adapter layer, `CYBERTRAIN_WORKER=0`.
