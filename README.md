**English** | [Українська](README.uk.md) | [Русский](README.ru.md)

# OpenEBS Mayastor multi-arch image builder

A GitHub Actions workflow that builds the OpenEBS Mayastor images for `linux/amd64` and `linux/arm64` and publishes
them as multi-arch images. Upstream publishes amd64 only.

Apart from the two patches below, it does not change the upstream code: it checks out `openebs/mayastor`, `openebs/mayastor-extensions` and
`openebs/mayastor-control-plane` at the same git tag and runs their own `./scripts/release.sh` (Nix) natively on an
amd64 and an arm64 runner, then merges the two builds into one multi-arch tag.

Fork of [dzervas/openebs-mayastor-arm64](https://github.com/dzervas/openebs-mayastor-arm64).

> [!NOTE]
> One small patch is applied to the `mayastor` build on the arm64 runner (`--with-crypto` for SPDK), see
> https://github.com/openebs/openebs/issues/3789#issuecomment-3056414733. The job fails if upstream changes that line.

### Stable NVMe hostid without DMI (`mayastor-control-plane`, tag suffix `-hostid`)

`nvmeadm` in `csi-node` (it makes every NVMe-oF connection of a node; `agent-ha-node` asks it to) sends the kernel a hostid taken from
`/sys/class/dmi/id/product_uuid` and, when there is none, a random UUID per process. Boards without DMI (Raspberry Pi
CM4 and other arm64 boards with a device tree) get a new hostid on every csi-node restart; while an NVMe-oF connection
made by the previous csi-node is alive, the kernel refuses new ones with the same hostnqn:

```
nvme_fabrics: found same hostnqn nqn.2019-05.io.openebs:node-name:<node> but different hostid <uuid>
attach failed: IO error: Invalid argument (os error 22)
```

[patches/nvmeadm-stable-hostid.patch](patches/nvmeadm-stable-hostid.patch) keeps the DMI UUID first and then falls back
to a name-based UUID (version 8) of the device-tree serial number (`/sys/firmware/devicetree/base/serial-number`), then
of `/etc/machine-id`; a random UUID only if none exists. Nodes with DMI keep their hostid. The job fails if the patch
does not apply or if the `csi-node` image lacks it. These images are tagged `<tag>-hostid`
(`v2.12.2-hostid`); the other repositories keep the plain tag.

Rolling it out changes the hostid of a node without DMI once more: drain such nodes one at a time (or move the pods
with Mayastor volumes away) after the new csi-node starts, so that the old connections close.

## Build

Pick the Mayastor tag that matches the OpenEBS chart: the `mayastor` dependency version in its `Chart.yaml`
(OpenEBS 4.6.2 → Mayastor `v2.12.2`).

```bash
gh workflow run build.yaml -R extoor/openebs-mayastor-arm64 -f tag=v2.12.2
# only the patched control plane (agents, csi-node, ...):
gh workflow run build.yaml -R extoor/openebs-mayastor-arm64 -f tag=v2.12.2 -f repos=mayastor-control-plane
gh run watch -R extoor/openebs-mayastor-arm64 <run-id>
```

Jobs:

- `setup` — checks the inputs, makes the matrix (`repos`, default all three);
- `build` — repositories × 2 architectures; pushes `ghcr.io/extoor/openebs/mayastor-<name>:<tag>-<arch>`. Fails if
  no `openebs/*:<tag>` image was built;
- `merge` — creates `ghcr.io/extoor/openebs/mayastor-<name>:<tag>` from both architectures and fails if the two builds
  made different sets of images or a merged tag lacks `linux/amd64` or `linux/arm64`.

Check a result:

```bash
docker buildx imagetools inspect ghcr.io/extoor/openebs/mayastor-io-engine:v2.12.2   # linux/amd64 + linux/arm64
```

## Usage

Helm values for the `openebs/openebs` chart (checked with 4.6.2 and `helm template`):

```yaml
mayastor:
  image:
    registry: ghcr.io/extoor
    repo: openebs          # the chart adds mayastor-<name>:<chart's Mayastor tag>
    repoTags:
      controlPlane: v2.12.2-hostid   # the patched control plane (see above)
  # The chart pins Mayastor to amd64 nodes. A null value removes the key; `{}` would be merged and keep it.
  nodeSelector:
    kubernetes.io/arch: null
  io_engine:
    nodeSelector:
      kubernetes.io/arch: null   # keeps "openebs.io/engine: mayastor"
```

In OpenEBS 4.6.2 every third-party image of the chart (etcd, NATS, Loki, Alloy, CSI sidecars, OpenEBS helpers) is
multi-arch, so the old overrides for etcd and `os-shell` are no longer needed. Do not set `mayastor.csi.image`: it is
the registry of the upstream CSI sidecars (`registry.k8s.io/sig-storage`), not of the Mayastor images.
