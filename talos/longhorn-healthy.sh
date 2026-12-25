#!/usr/bin/env bash
# topf healthcheckProvider, called after each changed node as:
#   longhorn-healthy.sh healthcheck <clusterName> <nodeName>
# Waits until all attached Longhorn volumes have their replicas back, so that the next node
# never takes down the last copy. Read-only. Uses the current kubectl context.
#
# Right after a reboot, Longhorn can still report the state from before it. The volumes must
# therefore stay healthy for STABLE seconds, with every Longhorn node ready.
set -euo pipefail

# Detached volumes are unused and always report "unknown".
healthy() {
  kubectl get nodes.longhorn.io -A -o json --request-timeout=10s | jq -e '
    all(.items[]; any(.status.conditions[]?; .type == "Ready" and .status == "True"))' > /dev/null &&
  kubectl get volumes.longhorn.io -A -o json --request-timeout=10s | jq -e '
    [.items[] | select(.status.state != "detached" and .status.robustness != "healthy")]
    | length == 0' > /dev/null
}

deadline=$((SECONDS + ${TIMEOUT:-7200}))
healthy_since=
while true; do
  if healthy; then
    healthy_since=${healthy_since:-$SECONDS}
    if ((SECONDS - healthy_since >= ${STABLE:-90})); then exit 0; fi
  else
    healthy_since=
  fi
  if ((SECONDS >= deadline)); then
    echo "Longhorn volumes still not healthy" >&2
    exit 1
  fi
  sleep "${INTERVAL:-15}"
done
