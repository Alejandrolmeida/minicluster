#!/bin/sh
set -eu

config_dir="${HOME}/.config/fluent-bit"
state_dir="${HOME}/.local/share/fluent-bit"
image='fluent/fluent-bit:5.1.5@sha256:25435e66b8da34975a615979e1297163f93690011d4d1900b6fa542e84ffb35f'

test -r "${config_dir}/fluent-bit.conf"
test -r "${config_dir}/parsers.conf"
test -r "${config_dir}/cluster.env"
test -d /run/log/journal
test -d /var/lib/docker/containers

docker_gid="$(getent group docker | cut -d: -f3)"
test -n "${docker_gid}"
mkdir -p "${state_dir}/storage"
chgrp docker "${state_dir}" "${state_dir}/storage"
chmod 0775 "${state_dir}" "${state_dir}/storage"

docker rm -f fluent-bit >/dev/null 2>&1 || true
docker run -d \
  --name fluent-bit \
  --restart unless-stopped \
  --memory=128m \
  --cpus=0.25 \
  --pids-limit=64 \
  --group-add "${docker_gid}" \
  --network host \
  --read-only \
  --tmpfs /tmp:rw,noexec,nosuid,size=32m \
  --cap-drop ALL \
  --security-opt no-new-privileges \
  -v "${config_dir}/fluent-bit.conf:/fluent-bit/etc/fluent-bit.conf:ro" \
  -v "${config_dir}/parsers.conf:/fluent-bit/etc/parsers.conf:ro" \
  -v "${state_dir}:/var/lib/fluent-bit:rw" \
  -v /run/log/journal:/run/log/journal:ro \
  -v /var/lib/docker/containers:/var/lib/docker/containers:ro \
  --env-file "${config_dir}/cluster.env" \
  --log-opt max-size=5m \
  --log-opt max-file=2 \
  "${image}" \
  -c /fluent-bit/etc/fluent-bit.conf
