# Redefines all/01-tailscale.yaml.tpl to also advertise this node's LAN address as a
# subnet route, so remote nodes (talos-3) reach it directly.
# The route must be approved in the Tailscale admin console.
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
  - TS_ROUTES={{ .Node.Data.lanIP }}/32
