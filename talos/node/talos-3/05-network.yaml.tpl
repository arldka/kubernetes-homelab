# Installed away from the cluster LAN: take address, gateway from DHCP instead of the
# static 192.168.1.x used by talos-1/talos-2 (node/<host>/02-network.yaml.tpl).
machine:
  network:
    interfaces:
      - deviceSelector:
          hardwareAddr: {{ .Node.Data.hardwareAddr }}
        dhcp: true
