# Redefines all/01-tailscale.yaml.tpl to also advertise this node's LAN address as a
# subnet route, so remote nodes (talos-4) reach it directly.
# The route must be approved in the Tailscale admin console.
apiVersion: v1alpha1
kind: ExtensionServiceConfig
name: tailscale
$patch: delete
---
# talos-3 used to be remote and to accept routes. That is saved in Tailscale's state, and
# "tailscale up" fails if a saved setting is just left out, so it is turned off explicitly.
apiVersion: v1alpha1
kind: ExtensionServiceConfig
name: tailscale
environment:
  - TS_AUTHKEY={{ .Node.Data.tsKey }}
  - TS_TAILSCALED_EXTRA_ARGS=--port=41641
  - TS_ROUTES={{ .Node.Data.lanIP }}/32
  - TS_EXTRA_ARGS=--accept-routes=false
