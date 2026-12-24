# Remote site: address and gateway come from its DHCP server.
machine:
  network:
    interfaces:
      - deviceSelector:
          hardwareAddr: {{ .Node.Data.hardwareAddr }}
        dhcp: true
