# kubernetes-homelab

GitOps repository for a four-node Talos Linux homelab cluster. Talos machine configuration is managed with [topf](https://github.com/postfinance/topf). Everything inside the cluster is reconciled by [Flux](https://fluxcd.io). Secrets are encrypted with [SOPS](https://github.com/getsops/sops) and age.

## Cluster

| Node     | Role          | Notes                                         |
|----------|---------------|-----------------------------------------------|
| `talos-1`| control-plane | Single control plane, etcd and kube-apiserver |
| `talos-2`| worker        |                                               |
| `talos-3`| worker        | Framework Laptop 16, single 1 TB NVMe shared with Longhorn, SecureBoot + TPM disk encryption |
| `talos-4`| worker        | Permanently at the remote site. Ryzen 5 5600X, 32 GB RAM, Radeon RX 6600 series GPU, single 2 TB NVMe shared with Longhorn, SecureBoot + TPM disk encryption, gVisor |

- **OS:** Talos Linux (bare metal), with system extensions defined in `talos/schematics/`: iscsi-tools, util-linux-tools, nfs-utils, amd-ucode, realtek-firmware and tailscale (plus amdgpu on talos-3 and talos-4, and gvisor on talos-4).
- **CNI:** Cilium, installed by Flux. Talos' built-in Flannel is deleted (`talos/all/07-no-flannel.yaml`).
- **Storage:** Longhorn on a dedicated user volume (`talos/all/06-longhorn.yaml`), plus the NFS CSI driver. talos-3 and talos-4 have a single disk, so `talos/node/<host>/` caps EPHEMERAL (100 GiB on talos-3, 500 GiB on talos-4) and puts the Longhorn volume on the system disk.
- **Encryption:** talos-3 and talos-4 encrypt STATE, EPHEMERAL and the Longhorn volume (LUKS2, TPM-sealed keys, SecureBoot via the `metal-installer-secureboot` image). Talos-1 and talos-2 are not encrypted yet.
- **Access:** nodes run the Tailscale extension, and the kube-apiserver cert includes the `<host>.<tailnet>` MagicDNS name as a SAN.

## Regions and storage placement

Nodes carry the standard `topology.kubernetes.io/region` label, set in `talos/node/<host>/`:

| Region      | Site        | Nodes                              |
|-------------|-------------|------------------------------------|
| `fr-north1` | Main site   | `talos-1`, `talos-2`, `talos-3` (and the NAS) |
| `fr-west1`  | Remote site | `talos-4`               |

- **Apps that use the NAS** require `fr-north1` through nodeAffinity. So does `immich-pg`, to stay next to immich-server.
- **VictoriaLogs and VictoriaMetrics** also require `fr-north1`, to keep their replicas off the slow link between the sites.
- **Everything else** can run on any node.

| StorageClass          | Use for                 | Replicas | Data locality |
|-----------------------|-------------------------|----------|---------------|
| `longhorn` (default)  | pods that run anywhere  | 2, on any node | `best-effort`: one replica follows the pod |
| `longhorn-fr-north1`  | pods pinned to `fr-north1`    | 2, on two of its three nodes | `disabled`: the pod may use a copy on another node of the site |

PVCs created before these classes keep `storageClassName: longhorn`, which is immutable. Their volumes were patched in place (`nodeSelector`, `numberOfReplicas`, `dataLocality` on `volumes.longhorn.io`). If such a PVC for a pinned app is ever recreated, switch it to `longhorn-fr-north1`.

`topology.kubernetes.io/zone` is deliberately not set: Longhorn spreads replicas across zones, which would push second replicas to the remote site.

**Moving a node to another region:** change the label and the `default-node-tags` annotation in `talos/node/<host>/`, then run `topf apply`. Longhorn only reads the annotation while its node tags are empty, so also update them by hand:

```sh
kubectl -n longhorn-system patch nodes.longhorn.io <host> --type merge -p '{"spec":{"tags":["<region>"]}}'
```

## Services on the home network

Cilium can give a service its own address on `192.168.1.0/24`, so that devices there reach it without Tailscale. One node answers for the address, and another takes over if it fails. Settings: `infrastructure/configs/cilium/`.

- **To add one:** create a `LoadBalancer` service with the label `lan.arldka.cloud/expose: "true"` and `loadBalancerClass: io.cilium/l2-announcer`. Choose a free address from the pool (`192.168.1.201` to `.253`, outside the router's DHCP range) with the annotation `lbipam.cilium.io/ips`, and list it above. Without the annotation, Cilium picks one.
- **Keep `externalTrafficPolicy: Cluster`** (the default). `Local` drops traffic when the answering node doesn't run the pod.
- **The Talos firewall doesn't cover these addresses**, since Cilium handles the traffic first. Use `loadBalancerSourceRanges`.

## Ingress firewall

`talos/all/09-firewall.yaml.tpl` (all nodes) and `talos/control-plane/06-firewall.yaml.tpl` (`talos-1`) block every incoming connection to the nodes that they don't list. Traffic between pods and services is not affected.

- **A new pod with `hostNetwork` or `hostPort`** needs its port added there, or other machines can't reach it.
- **A second control plane node** also needs ports 2379-2380 (etcd).
- **Tailscale** must keep listening on port 41641, set by `--port` in the Tailscale patches.
- **Test changes** on one node at a time with `topf --nodes-filter '^<host>$' apply --mode=try`, which reverts after one minute.

## Tailscale and Cilium on remote nodes

`talos-4` reaches the other nodes over Tailscale (so did `talos-3` until it moved to the main site on 2026-12-27), and Cilium's VXLAN tunnel runs on top of it. The two conflict in two ways. `talos/all/08-tailscale-cilium.yaml` fixes both with routing rules evaluated before Tailscale's own (5210+).

| Rule | Problem | Fix |
|------|---------|-----|
| 5200 | tailscaled offers every local address to its peers, including `cilium_host` (`10.244.x.x`). That address is only reachable through Tailscale, so using it loops. Seen as a 6-7 s cut every 69 s, per peer. | Tailscale's own packets (mark `0x80000/0xff0000`) can't reach the pod network. |
| 5201 | Cilium stores the pod identity in the packet mark. When `identity % 256 == 8`, its packets to a remote node look like Tailscale's own, skip its routes and are lost: that pod can't reach the other site at all. | Cilium's packets with that mark (`0x80400/0xff0400`) use Tailscale's table, 52. This covers pod to pod and pod to node. |

**Symptoms:** Longhorn replicas failing with `R/W Timeout. No response received in 8s`, controllers on a remote node losing leader election, or a single pod with no network.

**Check for the loop** (no recent lines is good):

```sh
talosctl -n <node> logs ext-tailscale --tail 3000 | grep 'now using 10.244'
```

**Check for colliding identities** (harmless with rule 5201):

```sh
kubectl get ciliumidentities -o name | awk -F/ '$2 % 256 == 8'
```

**Test on 2026-12-23**, with the rules on `talos-3` only: it switched to a pod address 19 times in the 11 minutes before and 0 times in the 6 minutes after. One probe per second for 5 minutes, both ways between `talos-3` and each other node, had no failures. The first version of rule 5201 (mask `0xff0f00`) missed traffic from a pod to a node, which kept the Grafana proxy from starting on `talos-3`.

If the pod CIDR changes, update rule 5200. Rule 5200 can go once Tailscale can ignore interfaces itself (PR 17762 below). Both can go if no node depends on Tailscale for cluster traffic.

**Sources**

- Loop, and rule 5200 on a similar Talos cluster: [DiverOfDark/homelab#1857](https://github.com/DiverOfDark/homelab/pull/1857)
- Mark collision and loop: [Why new Kubernetes connections disappeared between two nodes](https://pokgak.xyz/notes/cilium-vxlan-tailscale-fwmark-collision/). Rule 5201 is adapted from it: Talos rules can't match a port, so it matches Cilium's tunnel mark instead.
- Same two problems on k3s: [JoyoMDEV/homelab-infra#135](https://github.com/JoyoMDEV/homelab-infra/pull/135)
- Upstream: [tailscale#19797](https://github.com/tailscale/tailscale/issues/19797) (open), [tailscale#17762](https://github.com/tailscale/tailscale/pull/17762) (not merged)
- [Talos `RoutingRuleConfig` reference](https://docs.siderolabs.com/talos/v1.14/reference/configuration/network/routingruleconfig)

## Repository layout

```
.
├── talos/                  # Talos machine config, applied with topf
│   ├── topf.yaml           # cluster definition and nodes (SOPS-encrypted fields)
│   ├── secrets.yaml        # Talos secrets bundle (SOPS-encrypted)
│   ├── schematics/         # Image Factory schematics, one per node
│   ├── all/                # config patches for every node
│   ├── control-plane/      # patches for control-plane nodes
│   ├── worker/             # patches for worker nodes
│   └── node/<host>/        # per-node patches (install disk selection)
├── clusters/homelab/       # Flux entrypoint: flux-system and the top-level Kustomizations
├── infrastructure/
│   ├── controllers/        # cilium, longhorn, tailscale, cnpg, garage, operators, ...
│   └── configs/secrets/    # SOPS-encrypted Kubernetes secrets
├── monitoring/             # VictoriaMetrics, VictoriaLogs, Grafana, exporters
├── apps/homelab/           # applications (media server, from its own Git repo)
├── .sops.yaml              # SOPS creation rules
├── updatecli/              # dependency updates: one manifest per component
├── updatecli-compose.yaml  # updatecli entry point
└── .gitlab-ci.yml          # secret detection, kustomize build, updatecli
```

Files ending in `.tpl` in `talos/` are Go templates. They are rendered per node using values from `topf.yaml` such as `.Node.Host`, `.Node.Data.lanIP` and `.Data.tailnetName`.

## Flux

`clusters/homelab/` defines these Kustomizations. All of them decrypt with the `sops-age` secret.

| Kustomization               | Path                        | Prune |
|-----------------------------|-----------------------------|-------|
| `infrastructure-controllers`| `./infrastructure/controllers` | yes |
| `infrastructure-configs`    | `./infrastructure/configs`  | yes   |
| `monitoring`                | `./monitoring`              | yes   |
| `apps`                      | `./apps/homelab`            | yes   |

## Secrets

SOPS rules are in `.sops.yaml`:

| Path                                | Encrypted fields               |
|-------------------------------------|--------------------------------|
| `infrastructure/configs/secrets/*`  | `data`, `stringData`           |
| `talos/secrets.yaml`                | whole file                     |
| `talos/topf.yaml`                   | `data` (MAC covers only encrypted fields, so plain values can be edited without the key) |

You need the age private key to edit them (`SOPS_AGE_KEY_FILE`). For example:

```sh
sops talos/topf.yaml
sops -d infrastructure/configs/secrets/grafana-admin.yaml
```

Never commit plaintext secrets. CI runs GitLab secret detection on every push.

## Grafana MCP server

`monitoring/grafana-mcp/` lets MCP clients such as Claude Code search dashboards, query metrics and logs, read alerts, and create or update dashboards and folders. Its other write tools are off (`--disable-write`), and it is only reachable over the tailnet, with a bearer token.

Dashboards it creates are stored in Grafana's database, not in this repository. To keep one in Git, export it into a `GrafanaDashboard` in `monitoring/grafana/`.

Add it to Claude Code for your user, which keeps the token out of the repository:

```sh
claude mcp add --scope user --transport http grafana https://grafana-mcp.<tailnet>/mcp \
  --header "Authorization: Bearer $(kubectl -n monitoring get secret grafana-mcp-secret -o jsonpath='{.data.server-token}' | base64 -d)"
```

## Dependency updates

[updatecli](https://www.updatecli.io/) opens merge requests. A scheduled GitLab pipeline runs `updatecli compose apply`.

**One component = one file in `updatecli/updatecli.d/` = one pipeline = one branch.** No two files write the same line, so a component never gets two merge requests. Each file holds the component's `actions` (title, `automerge`, labels, MR note), `sources` and `targets`, so what it does is readable in the file itself.

| Shared | Role |
|--------|------|
| `updatecli-compose.yaml` | entry point, lists `updatecli/values.yaml` |
| `updatecli/values.yaml` | GitLab owner, repository, branch |
| `updatecli/updatecli.d/_scm.yaml` | [partial](https://www.updatecli.io/docs/core/configuration/) prepended to every manifest: the `default` GitLab scm |

**Default policy:** stay within the deployed major (`^current`) and automerge. A new major opens no merge request: **bump majors by hand.**

| Component | Policy |
|-----------|--------|
| `talos`, `kubernetes`, `cnpg` | One MR at a time: newest patch of the next minor, or of the current minor if there is none. Never automerged. **Merging Talos or Kubernetes does not upgrade the cluster:** see [Talos (topf)](#talos-topf). |
| `immich`, `immich-postgres`, `adventurelog-postgres`, `picsou`, `updatecli` | Take every release, never automerged (migrations, `ALTER EXTENSION`, the pipeline's own write token) |
| `cloudflared` | Calendar versions: takes everything, automerged |
| `adventurelog`, `metrics-server`, `plugin-barman-cloud`, `victoria-metrics-operator`, `*-datasource` | 0.x: `^0.14.0` means 0.14.x, so minors are bumped by hand |
| `garage-operator` | 0.x, never automerged: minors change the CRDs |
| `litellm` | LTS line only (1.108.x), never automerged (holds provider keys, compromised releases in 2026, migrations). The next LTS line is bumped by hand |

**Add a component:** copy the closest file, change `name`, `pipelineid`, `title` and the file, key and image.

```sh
updatecli compose validate                                 # offline check
GITHUB_TOKEN=... updatecli compose diff --local-checkout   # dry run on local files
```

**GitLab requirements**

- Settings > Merge requests > **Pipelines must succeed**. Without it, an automerge can land before the `kustomize` job has checked the build.
- CI variables `UPDATECLI_GITLAB_TOKEN` (scopes `api`, `write_repository`) and `GITHUB_TOKEN` (no scopes). Give `UPDATECLI_GITLAB_TOKEN` the environment scope `updatecli`, so that only `updatecli-apply` receives it.
- A pipeline schedule. Failed pipelines are retried once. The job fails if they fail again, for example because a token expired. Updates that worked are still applied.

## Backups

Everything ends up on the NAS, which copies its data off-site to a Hetzner Storage Box. That copy is configured on the NAS, not in this repository: a new backup folder has to be added there too.

| What | How | When (UTC) | Kept | Where |
|------|-----|------------|------|-------|
| etcd | `etcd-backup` CronJob, encrypted with the SOPS age key | 01:00 | 30 | NFS: `/volume1/Main/backups/etcd` |
| Longhorn volumes that opt in | Longhorn `daily-backup` job | 01:30 | 14 | SMB: shared folder `longhorn-backups` (Longhorn needs NFSv4, the NAS only shares v3) |

etcd and Longhorn write to the NAS directly, so their backups can be read without a running cluster. Garage couldn't offer that: it needs Longhorn.

Databases go to Garage with CloudNativePG's Barman Cloud plugin: WAL continuously, a base backup daily from 02:00, kept 14 days (`infrastructure/configs/postgres-backups/`). If Garage is down for long, WAL fills the database volume and stops the database: check `kubectl get cluster -A` after a Garage problem.

**Back up another Longhorn volume:** add the labels `recurring-job.longhorn.io/source: enabled` and `recurring-job-group.longhorn.io/backup: enabled` to its PVC. Logs, metrics and caches are left out on purpose.

**Restore etcd** on a reinstalled talos-1, instead of a normal bootstrap (needs the age private key):

```sh
sops decrypt --input-type json --output-type binary etcd-<date>.snapshot.gz.sops | gunzip > etcd.snapshot
talosctl -n <talos-1 ip> bootstrap --recover-from=./etcd.snapshot
```

**Restore a volume:** Longhorn UI > Backups > Restore, then create the PV and PVC from the restored volume.

**Restore a database** into a new cluster next to the old one, then point the app to it or copy the data. Use the same `imageName`, and add `recoveryTarget.targetTime` under `recovery` for a point in time:

```yaml
spec:
  instances: 1
  bootstrap:
    recovery:
      source: origin
  externalClusters:
  - name: origin
    plugin:
      name: barman-cloud.cloudnative-pg.io
      parameters:
        barmanObjectName: <name>-pg-backups
        serverName: <name>-pg
```

## Operating the cluster

### Talos (topf)

Run these from `talos/` with the age key available. See the topf documentation for the exact commands and flags.

- **Config changes:** edit the patches or `topf.yaml`, then apply with topf.
- **Talos upgrades:** bump `talosVersion` in `topf.yaml`, then run `topf --nodes-filter '^<host>$' upgrade --drain-timeout 15m` for one node at a time, `talos-1` last. After each changed node, topf waits for the Longhorn volumes to be healthy (`longhorn-healthy.sh`). Run `topf apply` once all nodes are upgraded.
- **Kubernetes upgrades:** run `talosctl -n <talos-1 ip> upgrade-k8s --to <version>` (first with `--dry-run`), then set `kubernetesVersion` in `topf.yaml`, or the next `topf apply` downgrades it. `topf upgrade` doesn't upgrade Kubernetes.
- **Where topf connects:** each node's `ip` is used for the Talos API. `clusterEndpoint` is used for Kubernetes API access, such as draining nodes. Both must be reachable from where you run topf. If you run it over Tailscale, use the MagicDNS names, not LAN addresses.
- **Control-plane upgrades:** there is a single control plane, so the API is down while `talos-1` reboots. Keep LAN or console access in case the Tailscale extension doesn't come back.

### Flux

Push to `main` and Flux reconciles. To force a sync:

```sh
flux reconcile source git flux-system
flux reconcile kustomization infrastructure-controllers --with-source
flux get kustomizations
```

## Prerequisites

`talosctl`, `topf`, `kubectl`, `flux`, `sops` and `age`.

## talos-4 (remote, permanent)

talos-4 is installed away from the cluster LAN (DHCP) and joins over Tailscale: its kubelet node IP is its Tailscale address. It reaches the other nodes and the NAS on their `192.168.1.x` addresses through `/32` subnet routes that talos-1, talos-2 and talos-3 advertise (`TS_ROUTES` in `talos/node/<host>/`; the NAS address is `data.nasIP` in `topf.yaml`). Approve the routes in the Tailscale admin console. Only talos-4 accepts them (`--accept-routes`). Its site uses `192.168.128.0/24`, which doesn't overlap with the cluster LAN.

It is the only node with the gVisor extension. `talos/node/talos-4/08-gvisor.yaml` raises `user.max_user_namespaces`, which gVisor needs and Talos sets to 0 by default.

**Install** (erases the whole NVMe), from `talos/`, on the same LAN as the node booted in maintenance mode:

1. Add the node's Tailscale auth key as `data.tsKey` with `sops topf.yaml`. Rendering fails without it.
2. Register the schematic with the Image Factory, or the installer image can't be pulled: `topf --submit-to-factory schematic-ids`.
3. `topf --nodes-filter talos-4 apply`
4. Once it is on the tailnet, replace its `ip` in `topf.yaml` with its Tailscale address.
