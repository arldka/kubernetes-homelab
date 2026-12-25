# Blocks everything that is not allowed here or in control-plane/06-firewall.yaml.tpl.
# Talos itself always allows replies, limited ICMP and traffic between pods and services.
{{- $cluster := list "192.168.1.0/24" "100.64.0.0/10" "fd7a:115c:a1e0::/48" "10.244.0.0/16" }}
apiVersion: v1alpha1
kind: NetworkDefaultActionConfig
ingress: block
---
# Cilium health and Hubble, node-exporter, kubelet
apiVersion: v1alpha1
kind: NetworkRuleConfig
name: node-services
portSelector:
  ports:
    - 4240
    - 4244
    - 9100
    - 10250
  protocol: tcp
ingress:
{{- range $cluster }}
  - subnet: {{ . }}
{{- end }}
---
# Pod traffic between nodes
apiVersion: v1alpha1
kind: NetworkRuleConfig
name: cilium-vxlan
portSelector:
  ports:
    - 8472
  protocol: udp
ingress:
{{- range $cluster }}
  - subnet: {{ . }}
{{- end }}
---
# 192.168.128.0/24 is the remote site's LAN, a way in if Tailscale fails on talos-3 or talos-4.
apiVersion: v1alpha1
kind: NetworkRuleConfig
name: talos-api
portSelector:
  ports:
    - 50000
  protocol: tcp
ingress:
{{- range $cluster }}
  - subnet: {{ . }}
{{- end }}
  - subnet: 192.168.128.0/24
---
# Direct connections from any peer. The port is set in the Tailscale patches.
apiVersion: v1alpha1
kind: NetworkRuleConfig
name: tailscale
portSelector:
  ports:
    - 41641
  protocol: udp
ingress:
  - subnet: 0.0.0.0/0
  - subnet: ::/0
