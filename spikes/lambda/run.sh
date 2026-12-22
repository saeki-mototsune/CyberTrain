#!/bin/sh
# The function's handler: Lambda Web Adapter (AWS_LAMBDA_EXEC_WRAPPER=/opt/bootstrap)
# runs this, then forwards each invocation to the port below.
# /var/task is read-only, so the demo database lives in /tmp.
[ -f /tmp/blog.sqlite3 ] || cp /var/task/seed/blog.sqlite3 /tmp/blog.sqlite3
export CYBERTRAIN_DATABASE=/tmp/blog.sqlite3
export LD_LIBRARY_PATH="/var/task/lib:${LD_LIBRARY_PATH}"
cd /var/task
exec ./blog server
