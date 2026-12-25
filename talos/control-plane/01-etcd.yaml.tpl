# Talos 1.15 rejects .cluster.etcd, Talos 1.14 rejects EtcdMemberConfig. Keep only the
# EtcdMemberConfig part once talos-1 runs 1.15.
{{ if semverCompare ">= 1.15.0-0" (.Node.RuntimeData.TalosVersion | default .TalosVersion) -}}
apiVersion: v1alpha1
kind: EtcdMemberConfig
advertisedSubnets:
  - 192.168.1.0/24
extraArgs:
  listen-metrics-urls: http://0.0.0.0:2381
{{- else -}}
cluster:
  etcd:
    advertisedSubnets:
      - 192.168.1.0/24
    extraArgs:
      listen-metrics-urls: http://0.0.0.0:2381
{{- end }}
