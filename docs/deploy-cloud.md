# Deploying to AWS Fargate or Google Cloud

The image that `cybertrain new` writes for [Kamal](deploy-kamal.md) (its
`Dockerfile`) also runs on a managed container service. This document
shows two: **AWS Fargate** (Amazon ECS) and **Google Cloud** (Cloud Run, or
a Compute Engine VM). It assumes you have read what the image is in
[deploy-kamal.md](deploy-kamal.md) (the table at its top); the rest of that
guide is not needed.

The names used below; replace them with yours:

| Item | Value in this document |
| --- | --- |
| App name (what you passed to `cybertrain new`) | `notes` |
| Domain | `notes.example.com` |
| AWS account and region | `123456789012`, `ap-northeast-1` |
| Google Cloud project and region | `my-project`, `asia-northeast1` |

These steps are not run by CI: CI builds and smoke-tests the Kamal image of
[examples/blog](../examples/blog#deploying-with-kamal), which is the image
used here, but nothing here is checked against a real AWS or Google Cloud
account. The consoles and command-line tools of both change over time;
where a command here disagrees with the provider's documentation, follow
the provider.

## 1. Choose: a container service or a VM

A container on Fargate or Cloud Run has no disk of its own that outlives
it: everything it writes is gone when the task or instance is replaced,
which every deploy does. That decides the database.

- **SQLite** (the default) needs its file on a disk that stays, on one
  host. Do not put it on a network file system (Amazon EFS, Filestore, a
  Cloud Storage mount): the app runs SQLite in WAL mode, and SQLite's own
  documentation says WAL does not work over a network file system, and
  that its file locking there cannot be relied on. For a SQLite app, run a
  VM and deploy to it with Kamal: an EC2 or Lightsail instance on AWS, a
  Compute Engine instance on Google Cloud ([section 4](#4-google-cloud-compute-engine-and-kamal)).
- **MySQL** (`cybertrain new notes --database=mysql`, or an existing app
  moved over as [Configuration, "MySQL"](guide/configuration.md#mysql)
  explains) keeps its data in a managed database (Amazon RDS, Cloud SQL),
  so the container holds nothing that must survive. That is what Fargate
  ([section 2](#2-aws-fargate)) and Cloud Run
  ([section 3](#3-google-cloud-cloud-run-and-cloud-sql)) need.

| | Fargate + RDS | Cloud Run + Cloud SQL | VM + Kamal (EC2, Compute Engine) |
| --- | --- | --- | --- |
| Database | MySQL 8.0 (RDS) | MySQL 8.0 (Cloud SQL) | SQLite on the VM's disk, or MySQL |
| HTTPS | Application Load Balancer, certificate from ACM | Cloud Run itself (`*.run.app`, or a mapped domain) | kamal-proxy, Let's Encrypt |
| Servers to patch | None | None | The VM |
| Uploaded files (`storage/uploads/`) | Lost on each deploy unless `storage/` is on EFS | Lost on each deploy unless `storage/` is a Cloud Storage volume | On the Docker volume |

Two limits apply to every row:

- **Several copies need MySQL and shared uploads.** On MySQL any number of
  copies can share the database: jobs, streams, leases and scheduled tasks
  hold across them ([Models, "MySQL"](guide/models.md#mysql)). This guide
  starts with one copy; to run more, raise Fargate's desired count or Cloud
  Run's maximum instances, keep the copies times `pool_size` (4) under the
  database's `max_connections`, keep uploads in S3-compatible storage
  rather than `storage/`, and create the first user before you scale out
  (the `--invite-only` setup token lives in one copy's memory). On SQLite
  the file is on one host: keep one copy.
- **The CPU of the build is the CPU of the server.** Spinel compiles inside
  the image, so building for another architecture under emulation is very
  slow. Build an x86-64 image on an x86-64 machine (or an arm64 image on
  arm64, for Fargate on Graviton), and tell the service which one it is.

## 2. AWS Fargate

What you end up with:

```
browser ──HTTPS──▶ Application Load Balancer (:443, ACM certificate)
                     └─ HTTP ──▶ Fargate task: notes (:3000)
                                   └─ TLS ──▶ RDS for MySQL 8.0 (:3306)
```

You need the AWS CLI, signed in (`aws configure` or `aws sso login`), and
Docker. The steps use the default VPC, which has public subnets; a
production setup would put the task and the database in private subnets.

### 2-1. The image and its registry (ECR)

RDS's certificate is signed by Amazon's own CA, which is not in Ubuntu's
store. Add it to the runtime stage of the `Dockerfile` that
`new --database=mysql` wrote, before its `USER app` line, as
[Configuration, "MySQL"](guide/configuration.md#mysql) explains for RDS:

```dockerfile
# Amazon RDS's CA, joined to the system's bundle (SSL_CERT_FILE replaces it
# for every TLS connection of the process).
ADD https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem /etc/ssl/certs/rds-global-bundle.pem
RUN chmod 644 /etc/ssl/certs/rds-global-bundle.pem && \
    cat /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/rds-global-bundle.pem > /etc/ssl/certs/app-ca.pem
ENV SSL_CERT_FILE=/etc/ssl/certs/app-ca.pem
```

Create the repository, build and push. Tag each image with its commit, so
that a rollback can name an earlier one:

```sh
aws ecr create-repository --repository-name notes
aws ecr get-login-password | docker login --username AWS --password-stdin 123456789012.dkr.ecr.ap-northeast-1.amazonaws.com
SPIN_DEBUG=1 cybertrain spin run gen -- --check     # gen/ must be committed and current
TAG=$(git rev-parse --short HEAD)
docker build -t 123456789012.dkr.ecr.ap-northeast-1.amazonaws.com/notes:$TAG .
docker push 123456789012.dkr.ecr.ap-northeast-1.amazonaws.com/notes:$TAG
```

The first build takes a few minutes because Spinel is compiled; it stays
in Docker's layer cache after that.

### 2-2. The database (RDS for MySQL)

Create an RDS for MySQL 8.0 instance (the console's "Create database",
Standard create, MySQL, a `db.t4g.micro` is enough to start), with a master
user, in the same VPC, **not** publicly accessible. Then create the
application's database and user from a host that can reach it (the master
user can):

```sql
CREATE DATABASE notes_production CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_bin;
CREATE USER 'app'@'%' IDENTIFIED BY 'A_LONG_RANDOM_PASSWORD';
GRANT ALL ON notes_production.* TO 'app'@'%';
```

The app's `DATABASE_URL` is then (`ssl_mode=verify`, the default, checks
RDS's certificate against the CA added in 2-1):

```
mysql://app:A_LONG_RANDOM_PASSWORD@notes.abc123.ap-northeast-1.rds.amazonaws.com:3306/notes_production
```

Snapshots and point-in-time recovery are RDS's: `db backup` is SQLite's and
does not work on MySQL.

### 2-3. The secrets (Secrets Manager)

```sh
aws secretsmanager create-secret --name notes/secret-key-base --secret-string "$(openssl rand -hex 32)"
aws secretsmanager create-secret --name notes/database-url --secret-string 'mysql://app:A_LONG_RANDOM_PASSWORD@notes.abc123.ap-northeast-1.rds.amazonaws.com:3306/notes_production'
```

Keep the secret key base: changing it signs everyone out. Other secrets
the app reads (`CYBERTRAIN_ENCRYPTION_KEY`, `CYBERTRAIN_TELEMETRY_DSN`; see
[deploy-kamal.md](deploy-kamal.md#8-3-prepare-the-secrets)) are added the
same way and listed under `secrets` below.

The task's execution role (`ecsTaskExecutionRole`, which the console
creates the first time) pulls the image and reads these secrets: give it
`secretsmanager:GetSecretValue` on `arn:aws:secretsmanager:ap-northeast-1:123456789012:secret:notes/*`.

### 2-4. The task definition

`task-definition.json`:

```json
{
  "family": "notes",
  "requiresCompatibilities": ["FARGATE"],
  "networkMode": "awsvpc",
  "cpu": "512",
  "memory": "1024",
  "runtimePlatform": { "cpuArchitecture": "X86_64", "operatingSystemFamily": "LINUX" },
  "executionRoleArn": "arn:aws:iam::123456789012:role/ecsTaskExecutionRole",
  "containerDefinitions": [
    {
      "name": "notes",
      "image": "123456789012.dkr.ecr.ap-northeast-1.amazonaws.com/notes:TAG",
      "essential": true,
      "portMappings": [{ "containerPort": 3000, "protocol": "tcp" }],
      "environment": [
        { "name": "CYBERTRAIN_TRUSTED_PROXIES", "value": "172.31.0.0/16" }
      ],
      "secrets": [
        { "name": "CYBERTRAIN_SECRET_KEY_BASE", "valueFrom": "arn:aws:secretsmanager:ap-northeast-1:123456789012:secret:notes/secret-key-base-AbCdEf" },
        { "name": "DATABASE_URL", "valueFrom": "arn:aws:secretsmanager:ap-northeast-1:123456789012:secret:notes/database-url-GhIjKl" }
      ],
      "stopTimeout": 15,
      "logConfiguration": {
        "logDriver": "awslogs",
        "options": {
          "awslogs-group": "/ecs/notes",
          "awslogs-region": "ap-northeast-1",
          "awslogs-stream-prefix": "notes",
          "awslogs-create-group": "true"
        }
      }
    }
  ]
}
```

- `TAG` is the tag pushed in 2-1. The two `valueFrom` are the full ARNs
  that `create-secret` printed (they end in six random characters).
  `cpuArchitecture` is `ARM64` for an
  image built on arm64.
- The image's `CMD` runs `./notes migrate`, then `exec ./notes` on
  `0.0.0.0:3000` (the `Dockerfile` sets `CYBERTRAIN_HOST` and `PORT`), so
  the migrations run before the new task serves.
- `CYBERTRAIN_TRUSTED_PROXIES` is the VPC's range (`172.31.0.0/16` in a
  default VPC): the load balancer connects from there, so its
  `X-Forwarded-For` gives `request.client_ip`, which the sign-in rate limit
  counts. Without it, every visitor counts as the load balancer.
- On `SIGTERM` the server finishes the requests in flight within 10
  seconds; `stopTimeout` leaves it that long before ECS kills it.

```sh
aws ecs register-task-definition --cli-input-json file://task-definition.json
```

### 2-5. The load balancer

In the console (EC2, Load Balancers), or with `aws elbv2`:

1. **A certificate**: request one for `notes.example.com` in AWS
   Certificate Manager, in the same region, and validate it by DNS.
2. **Security groups**: one for the load balancer, allowing 80 and 443
   from anywhere; one for the task, allowing 3000 from the load balancer's
   group only. The RDS instance's group allows 3306 from the task's group.
3. **A target group**: target type `ip`, protocol HTTP, port 3000, health
   check path `/up`. `/up` answers 503 when the app cannot read the
   database, and passes whatever the `Host`, so `CYBERTRAIN_HOSTS` and
   `CYBERTRAIN_FORCE_SSL` can be turned on later without breaking it.
4. **An Application Load Balancer**, internet-facing, in the default VPC's
   subnets, with a listener on 443 (HTTPS, the certificate, forwarding to
   the target group) and one on 80 that redirects to HTTPS.
5. **DNS**: point `notes.example.com` at the load balancer (an alias record
   in Route 53, or a CNAME to its DNS name).

The session cookie is `Secure` in production, so the site must be reached
over HTTPS: over plain HTTP every form gets `Invalid authenticity token`.

### 2-6. The cluster and the service

```sh
aws ecs create-cluster --cluster-name notes
aws ecs create-service --cluster notes --service-name notes \
  --task-definition notes --desired-count 1 --launch-type FARGATE \
  --deployment-configuration "minimumHealthyPercent=0,maximumPercent=100" \
  --network-configuration "awsvpcConfiguration={subnets=[subnet-aaaa,subnet-bbbb],securityGroups=[sg-task],assignPublicIp=ENABLED}" \
  --load-balancers "targetGroupArn=arn:aws:elasticloadbalancing:...:targetgroup/notes/...,containerName=notes,containerPort=3000" \
  --health-check-grace-period-seconds 60
```

- `--desired-count 1` with `minimumHealthyPercent=0,maximumPercent=100`
  stops the old task before the new one starts, so two copies never run
  at once. The price is a short outage on every deploy, while the new task
  starts and passes its health check. Two copies at once are safe on MySQL
  ([section 1](#1-choose-a-container-service-or-a-vm)), so the defaults
  (100 and 200), which start the new task first and leave no gap, work too
  once the old and the new release agree on the schema.
- `assignPublicIp=ENABLED` lets a task in a public subnet pull its image
  and reach Secrets Manager; in private subnets, use a NAT gateway or VPC
  endpoints instead.

Open https://notes.example.com.

### 2-7. Day-to-day operation

| To | Do |
| --- | --- |
| Deploy a change | Build and push a new tag (2-1), put it in `task-definition.json`, `aws ecs register-task-definition ...`, then `aws ecs update-service --cluster notes --service notes --task-definition notes` |
| Roll back | `aws ecs update-service --cluster notes --service notes --task-definition notes:REVISION`, an earlier revision. It does not undo migrations: roll the database back first (`db rollback` from the newer release) if one must be undone |
| Read the logs | `aws logs tail /ecs/notes --follow` |
| Run a command in the task (`./notes ...`) | Turn on ECS Exec (`--enable-execute-command` on the service, and a task role with the SSM permissions it needs), then `aws ecs execute-command --cluster notes --task TASK_ID --container notes --interactive --command "/bin/bash"` |
| Back up | RDS snapshots and point-in-time recovery |

Every change is a deploy, a change to a view too: the views are compiled
into the binary. An app with file uploads keeps them in `storage/uploads/`,
which a new task starts without; to keep them, mount an Amazon EFS file
system at `/app/storage` (an `efsVolumeConfiguration` volume in the task
definition). That holds the uploads only: the database stays on RDS.

## 3. Google Cloud: Cloud Run and Cloud SQL

What you end up with:

```
browser ──HTTPS──▶ Cloud Run (https://notes-....run.app, or your domain)
                     └─ HTTP ──▶ instance: app (:3000)
                                   └─ 127.0.0.1:3306 ──▶ cloud-sql-proxy (sidecar)
                                                          └─ TLS ──▶ Cloud SQL for MySQL 8.0
```

Cloud Run gives the service an HTTPS address of its own, so there is no
load balancer to set up. The app reaches Cloud SQL through the Cloud SQL
Auth Proxy, run beside it in the same instance (a sidecar): the proxy
handles the TLS and the authorization to Cloud SQL, and the app connects
to it on `127.0.0.1`, where `ssl_mode=disabled` is allowed.

You need the Google Cloud CLI (`gcloud`), signed in
(`gcloud auth login`, `gcloud config set project my-project`), and Docker.
Turn on the APIs once:

```sh
gcloud services enable run.googleapis.com sqladmin.googleapis.com artifactregistry.googleapis.com secretmanager.googleapis.com
```

### 3-1. The image and its registry (Artifact Registry)

Cloud Run runs x86-64 images: build on an x86-64 machine.

```sh
gcloud artifacts repositories create notes --repository-format=docker --location=asia-northeast1
gcloud auth configure-docker asia-northeast1-docker.pkg.dev
SPIN_DEBUG=1 cybertrain spin run gen -- --check
TAG=$(git rev-parse --short HEAD)
docker build -t asia-northeast1-docker.pkg.dev/my-project/notes/notes:$TAG .
docker push asia-northeast1-docker.pkg.dev/my-project/notes/notes:$TAG
```

### 3-2. The database (Cloud SQL for MySQL)

```sh
gcloud sql instances create notes-db --database-version=MYSQL_8_0 --edition=enterprise \
  --tier=db-g1-small --region=asia-northeast1
gcloud sql databases create notes_production --instance=notes-db --charset=utf8mb4 --collation=utf8mb4_0900_bin
gcloud sql users create app --instance=notes-db --password='A_LONG_RANDOM_PASSWORD'
gcloud sql instances describe notes-db --format='value(connectionName)'   # my-project:asia-northeast1:notes-db
```

The proxy encrypts the connection, but the app's side of it is plain TCP,
and over plain TCP MySQL 8.0's default `caching_sha2_password` cannot
always check a password: the connection is then refused with
`caching_sha2_password full authentication needs TLS (ssl_mode=verify)`
([Configuration, "MySQL"](guide/configuration.md#mysql)). If you see it,
switch the user to `mysql_native_password` (MySQL 8.0 still has it),
connecting with `gcloud sql connect notes-db --user=root`:

```sql
ALTER USER 'app'@'%' IDENTIFIED WITH mysql_native_password BY 'A_LONG_RANDOM_PASSWORD';
```

### 3-3. The secrets (Secret Manager) and the service account

```sh
printf '%s' "$(openssl rand -hex 32)" | gcloud secrets create notes-secret-key-base --data-file=-
printf '%s' 'mysql://app:A_LONG_RANDOM_PASSWORD@127.0.0.1:3306/notes_production?ssl_mode=disabled' \
  | gcloud secrets create notes-database-url --data-file=-

gcloud iam service-accounts create notes-run
for role in roles/cloudsql.client roles/secretmanager.secretAccessor; do
  gcloud projects add-iam-policy-binding my-project \
    --member=serviceAccount:notes-run@my-project.iam.gserviceaccount.com --role=$role
done
```

### 3-4. The service

`service.yaml`:

```yaml
apiVersion: serving.knative.dev/v1
kind: Service
metadata:
  name: notes
spec:
  template:
    metadata:
      annotations:
        autoscaling.knative.dev/minScale: '1'
        autoscaling.knative.dev/maxScale: '1'
        run.googleapis.com/cpu-throttling: 'false'
        run.googleapis.com/container-dependencies: '{"app":["cloud-sql-proxy"]}'
    spec:
      serviceAccountName: notes-run@my-project.iam.gserviceaccount.com
      containers:
      - name: app
        image: asia-northeast1-docker.pkg.dev/my-project/notes/notes:TAG
        ports:
        - containerPort: 3000
        env:
        - name: CYBERTRAIN_SECRET_KEY_BASE
          valueFrom:
            secretKeyRef: { name: notes-secret-key-base, key: latest }
        - name: DATABASE_URL
          valueFrom:
            secretKeyRef: { name: notes-database-url, key: latest }
        startupProbe:
          httpGet: { path: /up, port: 3000 }
          periodSeconds: 2
          failureThreshold: 60
        resources:
          limits: { cpu: '1', memory: 512Mi }
      - name: cloud-sql-proxy
        image: gcr.io/cloud-sql-connectors/cloud-sql-proxy:2.28.2
        args:
        - --port=3306
        - --health-check
        - --http-address=0.0.0.0
        - my-project:asia-northeast1:notes-db
        startupProbe:
          httpGet: { path: /startup, port: 9090 }
          periodSeconds: 1
          failureThreshold: 30
        resources:
          limits: { cpu: '1', memory: 256Mi }
```

- `TAG` is the tag pushed in 3-1. Use the newest release of the proxy
  image (its [releases](https://github.com/GoogleCloudPlatform/cloud-sql-proxy/releases));
  its health check listens on the port its documentation gives (9090 by
  default at the time of writing), which `startupProbe` must match.
- `container-dependencies` starts the app only once the proxy is up, so
  the app's `./notes migrate` can reach the database.
- `minScale` and `maxScale` of 1 keep exactly one instance
  ([section 1](#1-choose-a-container-service-or-a-vm)), and
  `cpu-throttling: 'false'` keeps its CPU between requests: the web process
  runs the jobs and scheduled tasks too, which a throttled CPU would stall.
  One instance is then billed all the time, like a small VM. While a new
  revision starts, the old one keeps serving until the new one passes its
  startup probe, so the two overlap for a moment, which MySQL allows
  ([section 1](#1-choose-a-container-service-or-a-vm)); raise `maxScale` to
  run more instances.
- `containerPort: 3000` is the port Cloud Run sends requests to, and sets
  `PORT` to it.
- On `SIGTERM` Cloud Run allows 10 seconds, the server's own limit for the
  requests in flight.

```sh
gcloud run services replace service.yaml --region=asia-northeast1
gcloud run services add-iam-policy-binding notes --region=asia-northeast1 \
  --member=allUsers --role=roles/run.invoker     # a public site: anyone may call it
```

The first command prints the service's URL, `https://notes-....run.app`.
To serve it at `notes.example.com`, map the domain (Cloud Run's "Manage
custom domains", where the region offers it) or put a Google Cloud
external Application Load Balancer in front; either issues the certificate.

`request.client_ip`, which the sign-in rate limit counts, comes from
`X-Forwarded-For` only for connections from a proxy the app trusts
(`CYBERTRAIN_TRUSTED_PROXIES`). To find the address Cloud Run's front end
connects from, turn on `c.log_tags = [:request_id, :remote_ip]` in
`config/app.rb` for one deploy and read it in the logs; then set
`CYBERTRAIN_TRUSTED_PROXIES` to that range under `env`.

### 3-5. Day-to-day operation

| To | Do |
| --- | --- |
| Deploy a change | Build and push a new tag (3-1), put it in `service.yaml`, `gcloud run services replace service.yaml --region=asia-northeast1` |
| Roll back | `gcloud run services update-traffic notes --region=asia-northeast1 --to-revisions=REVISION=100`, an earlier revision (`gcloud run revisions list --service=notes --region=asia-northeast1`). It does not undo migrations |
| Read the logs | `gcloud run services logs read notes --region=asia-northeast1`, or Logs Explorer in the console |
| Back up | Cloud SQL's automated backups and point-in-time recovery |

There is no shell into a running Cloud Run instance. For an operational
command (`./notes ...`), run the same image as a Cloud Run job with the
same proxy, secrets and service account, or use a VM. Uploaded files in
`storage/uploads/` are lost when the instance is replaced; to keep them,
mount a Cloud Storage bucket at `/app/storage` as a volume (Cloud Run's
"Cloud Storage volume mounts").

## 4. Google Cloud: Compute Engine and Kamal

The simplest way onto Google Cloud, and the one for a SQLite app: a VM,
deployed to with Kamal exactly as [deploy-kamal.md](deploy-kamal.md)
describes. Only the VM is Google's.

```sh
gcloud compute addresses create notes-ip --region=asia-northeast1
gcloud compute firewall-rules create notes-web --allow=tcp:80,tcp:443 --target-tags=notes-web
gcloud compute instances create notes --zone=asia-northeast1-b --machine-type=e2-small \
  --image-family=ubuntu-2404-lts-amd64 --image-project=ubuntu-os-cloud --boot-disk-size=20GB \
  --address=notes-ip --tags=notes-web
gcloud compute addresses describe notes-ip --region=asia-northeast1 --format='value(address)'
```

Point the domain's A record at the printed address. Then install Docker
on the VM and let your user run it (Compute Engine has no root login over
SSH, so Kamal connects as you; `gcloud compute ssh` creates the key the
first time, `~/.ssh/google_compute_engine`):

```sh
gcloud compute ssh notes --zone=asia-northeast1-b -- 'curl -fsSL https://get.docker.com | sudo sh && sudo usermod -aG docker $USER'
```

In `config/deploy.yml`, put the address under `servers`, set
`builder.arch` to `amd64` (an `e2` machine is x86-64; a `t2a` is arm64),
and tell Kamal who to connect as:

```yaml
ssh:
  user: YOUR_LOCAL_USER_NAME        # the user gcloud compute ssh created
  keys: [ "~/.ssh/google_compute_engine" ]
```

Then follow [deploy-kamal.md](deploy-kamal.md) from 8-3 (`kamal setup`,
then `kamal deploy`). Back up as it describes (SQLite's `.backup` of the
file on the Docker volume), and take disk snapshots in Compute Engine as a
second copy.
