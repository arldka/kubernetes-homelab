# Redefines all/01-tailscale.yaml.tpl to also advertise single LAN addresses as subnet
# routes (not the whole /24), so remote nodes (talos-3) can reach this node and the NAS.
# The routes must be approved in the Tailscale admin console.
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
  - TS_ROUTES={{ .Node.Data.lanIP }}/32,{{ .Data.nasIP }}/32
