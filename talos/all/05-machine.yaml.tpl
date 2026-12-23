machine:
  certSANs:
    - {{ .Node.Host }}.{{ .Data.tailnetName }}
