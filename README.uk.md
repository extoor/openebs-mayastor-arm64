[English](README.md) | **Українська** | [Русский](README.ru.md)

# Збірка мультиархітектурних образів OpenEBS Mayastor

Workflow GitHub Actions, який збирає образи OpenEBS Mayastor для `linux/amd64` і `linux/arm64` та публікує їх як
мультиархітектурні. Upstream публікує лише amd64.

Окрім двох патчів нижче, код upstream не змінюється: workflow бере `openebs/mayastor`, `openebs/mayastor-extensions` і
`openebs/mayastor-control-plane` на одному git-тезі та запускає їхній власний `./scripts/release.sh` (Nix) нативно на
раннері amd64 і на раннері arm64, потім склеює дві збірки в один мультиархітектурний тег.

Форк [dzervas/openebs-mayastor-arm64](https://github.com/dzervas/openebs-mayastor-arm64).

> [!NOTE]
> Під час збірки `mayastor` на раннері arm64 застосовується один маленький патч (`--with-crypto` для SPDK), див.
> https://github.com/openebs/openebs/issues/3789#issuecomment-3056414733. Якщо upstream змінить цей рядок, завдання
> впаде.

### Постійний NVMe hostid без DMI (`mayastor-control-plane`, суфікс тегу `-hostid`)

`nvmeadm` у `csi-node` (він робить усі NVMe-oF-підключення ноди; `agent-ha-node` просить його про це) передає ядру hostid з `/sys/class/dmi/id/product_uuid`, а якщо
його немає — випадковий UUID на кожен запуск процесу. Плати без DMI (Raspberry Pi CM4 та інші arm64 з device tree)
отримують новий hostid при кожному перезапуску csi-node; поки живе NVMe-oF-підключення, зроблене попереднім csi-node,
ядро відмовляє новим з тим самим hostnqn:

```
nvme_fabrics: found same hostnqn nqn.2019-05.io.openebs:node-name:<node> but different hostid <uuid>
attach failed: IO error: Invalid argument (os error 22)
```

[patches/nvmeadm-stable-hostid.patch](patches/nvmeadm-stable-hostid.patch) лишає UUID з DMI першим, а без нього
бере UUID за іменем (версія 8) із серійного номера device tree (`/sys/firmware/devicetree/base/serial-number`), потім з
`/etc/machine-id`; випадковий UUID — лише якщо немає нічого. У нод з DMI hostid не змінюється. Завдання падає, якщо патч
не накладається або його немає в образі `csi-node`. Ці образи отримують тег `<тег>-hostid`
(`v2.12.2-hostid`); решта репозиторіїв — звичайний тег.

Розгортання ще раз змінює hostid нод без DMI: після старту нового csi-node звільняйте такі ноди по одній (drain або
перенесення подів з томами Mayastor), щоб старі підключення закрилися.

## Збірка

Тег Mayastor обирається за чартом OpenEBS: версія залежності `mayastor` у його `Chart.yaml`
(OpenEBS 4.6.2 → Mayastor `v2.12.2`).

```bash
gh workflow run build.yaml -R extoor/openebs-mayastor-arm64 -f tag=v2.12.2
# лише пропатчений control plane (агенти, csi-node, …):
gh workflow run build.yaml -R extoor/openebs-mayastor-arm64 -f tag=v2.12.2 -f repos=mayastor-control-plane
gh run watch -R extoor/openebs-mayastor-arm64 <run-id>
```

Завдання:

- `setup` — перевіряє вхідні параметри, будує матрицю (`repos`, за замовчуванням усі три);
- `build` — репозиторії × 2 архітектури; публікує `ghcr.io/extoor/openebs/mayastor-<ім'я>:<тег>-<arch>`. Падає,
  якщо не зібрано жодного образу `openebs/*:<тег>`;
- `merge` — збирає `ghcr.io/extoor/openebs/mayastor-<ім'я>:<тег>` з обох архітектур; падає, якщо дві збірки дали
  різні набори образів або в склеєному тезі немає `linux/amd64` чи `linux/arm64`.

Перевірити результат:

```bash
docker buildx imagetools inspect ghcr.io/extoor/openebs/mayastor-io-engine:v2.12.2   # linux/amd64 + linux/arm64
```

## Використання

Values Helm для чарта `openebs/openebs` (перевірено на 4.6.2 через `helm template`):

```yaml
mayastor:
  image:
    registry: ghcr.io/extoor
    repo: openebs          # чарт додасть mayastor-<ім'я>:<тег Mayastor з чарта>
    repoTags:
      controlPlane: v2.12.2-hostid   # пропатчений control plane (див. вище)
  # Чарт прив'язує Mayastor до нод amd64. Значення null видаляє ключ; `{}` зіллється з ним і ключ залишиться.
  nodeSelector:
    kubernetes.io/arch: null
  io_engine:
    nodeSelector:
      kubernetes.io/arch: null   # "openebs.io/engine: mayastor" залишається
```

В OpenEBS 4.6.2 усі сторонні образи чарта (etcd, NATS, Loki, Alloy, сайдкари CSI, допоміжні образи
OpenEBS) мультиархітектурні, тому старі заміни для etcd і `os-shell` більше не потрібні. Не задавайте
`mayastor.csi.image`: це реєстр сайдкарів CSI upstream (`registry.k8s.io/sig-storage`), а не образів Mayastor.
