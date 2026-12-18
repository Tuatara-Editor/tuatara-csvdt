#!/usr/bin/env bash
# Installs musl-tools on an Ubuntu runner, for the static Linux builds.
#
#   install-musl-tools.sh
#
# Bounded, because an unbounded wait can hang with no output and no way to
# tell what apt is waiting on, and a step that hangs to the job timeout
# leaves no log at all. DPkg::Lock::Timeout makes apt give up rather than
# block forever when something else holds the dpkg lock, which
# unattended-upgrades does on a fresh runner; 'timeout' covers a mirror that
# accepts the connection and then says nothing.
#
# Two attempts. The first failure here is usually a mirror that stopped
# answering, and a whole build is the price of not trying twice; a second
# failure is reported rather than retried into silence.
set -uo pipefail
for attempt in 1 2; do
  if sudo DEBIAN_FRONTEND=noninteractive timeout 180 \
       apt-get -o DPkg::Lock::Timeout=60 update \
     && sudo DEBIAN_FRONTEND=noninteractive timeout 180 \
       apt-get -o DPkg::Lock::Timeout=60 install -y musl-tools; then
    echo "  ok  musl-tools installed on attempt $attempt"
    exit 0
  fi
  echo "::warning::apt failed or timed out on attempt $attempt"
  sleep 15
done
echo "::error::apt could not install musl-tools in two attempts, each command capped at three minutes."
exit 1
