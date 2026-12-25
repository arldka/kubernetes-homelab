# Redefines all/01-tailscale.yaml.tpl to also advertise this node's LAN address as a
# subnet route, so remote nodes (talos-3) reach it directly. It also advertises talos-1's
# address, as a way in if Tailscale fails on talos-1.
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
  - TS_ROUTES={{ .Node.Data.lanIP }}/32{{ range .Nodes }}{{ if eq .Host "talos-1" }},{{ .Data.lanIP }}/32{{ end }}{{ end }}
