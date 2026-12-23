machine:
  kubelet:
    # topf sets the version in the KubeletConfig document deleted below. Without this line,
    # Talos falls back to its own default version and downgrades the workers.
    image: ghcr.io/siderolabs/kubelet:v{{ .KubernetesVersion }}
    defaultRuntimeSeccompProfileEnabled: true
    extraMounts:
      - destination: /var/mnt/longhorn
        type: bind
        source: /var/mnt/longhorn
        options:
          - bind
          - rshared
          - rw
---
apiVersion: v1alpha1
kind: KubeletConfig
$patch: delete
