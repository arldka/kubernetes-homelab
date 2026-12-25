# Reach talos-1, talos-2 and the NAS on the cluster LAN through the /32 subnet routes
# they advertise. Remove --accept-routes when talos-3 moves onto that LAN.
apiVersion: v1alpha1
kind: ExtensionServiceConfig
name: tailscale
$patch: delete
---
apiVersion: v1alpha1
kind: ExtensionServiceConfig
name: tailscale
environment:
  - TS_AUTHKEY={{ .Node.Data.tsKey }}
  - TS_TAILSCALED_EXTRA_ARGS=--port=41641
  - TS_EXTRA_ARGS=--accept-routes
