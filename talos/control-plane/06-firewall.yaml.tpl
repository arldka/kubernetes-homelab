# API server, trustd and etcd metrics. talos-2 also uses talos-1's public IPv6 address, so its
# LAN prefix is allowed too. A second control plane node would also need 2379-2380 (etcd).
apiVersion: v1alpha1
kind: NetworkRuleConfig
name: control-plane
portSelector:
  ports:
    - 2381
    - 6443
    - 50001
  protocol: tcp
ingress:
  - subnet: 192.168.1.0/24
  - subnet: 100.64.0.0/10
  - subnet: fd7a:115c:a1e0::/48
  - subnet: 10.244.0.0/16
  - subnet: {{ .Data.lanIPv6 }}
