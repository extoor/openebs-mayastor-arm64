[English](README.md) | [Українська](README.uk.md) | **Русский**

# Сборка мультиархитектурных образов OpenEBS Mayastor

Workflow GitHub Actions, который собирает образы OpenEBS Mayastor для `linux/amd64` и `linux/arm64` и публикует их как
мультиархитектурные. Upstream публикует только amd64.

Кроме двух патчей ниже, код upstream не меняется: workflow берёт `openebs/mayastor`, `openebs/mayastor-extensions` и
`openebs/mayastor-control-plane` на одном git-теге и запускает их собственный `./scripts/release.sh` (Nix) нативно на
раннере amd64 и на раннере arm64, потом склеивает две сборки в один мультиархитектурный тег.

Форк [dzervas/openebs-mayastor-arm64](https://github.com/dzervas/openebs-mayastor-arm64).

> [!NOTE]
> При сборке `mayastor` на раннере arm64 применяется один маленький патч (`--with-crypto` для SPDK), см.
> https://github.com/openebs/openebs/issues/3789#issuecomment-3056414733. Если upstream изменит эту строку, задание
> упадёт.

### Постоянный NVMe hostid без DMI (`mayastor-control-plane`, суффикс тега `-hostid`)

`nvmeadm` в `csi-node` (он делает все NVMe-oF-подключения ноды; `agent-ha-node` просит его об этом) передаёт ядру hostid из `/sys/class/dmi/id/product_uuid`, а если
его нет — случайный UUID на каждый запуск процесса. Платы без DMI (Raspberry Pi CM4 и другие arm64 с device tree)
получают новый hostid при каждом перезапуске csi-node; пока живо NVMe-oF-подключение, сделанное прошлым csi-node, ядро
отказывает новым с тем же hostnqn:

```
nvme_fabrics: found same hostnqn nqn.2019-05.io.openebs:node-name:<node> but different hostid <uuid>
attach failed: IO error: Invalid argument (os error 22)
```

[patches/nvmeadm-stable-hostid.patch](patches/nvmeadm-stable-hostid.patch) оставляет UUID из DMI первым, а без него
берёт UUID по имени (версия 8) из серийного номера device tree (`/sys/firmware/devicetree/base/serial-number`), потом из
`/etc/machine-id`; случайный UUID — только если нет ничего. У нод с DMI hostid не меняется. Задание падает, если патч не
накладывается или его нет в образе `csi-node`. Эти образы получают тег `<тег>-hostid`
(`v2.12.2-hostid`); остальные репозитории — обычный тег.

Раскатка ещё раз меняет hostid нод без DMI: после старта нового csi-node освобождайте такие ноды по одной (drain или
перенос подов с томами Mayastor), чтобы старые подключения закрылись.

## Сборка

Тег Mayastor выбирается по чарту OpenEBS: версия зависимости `mayastor` в его `Chart.yaml`
(OpenEBS 4.6.2 → Mayastor `v2.12.2`).

```bash
gh workflow run build.yaml -R extoor/openebs-mayastor-arm64 -f tag=v2.12.2
# только пропатченный control plane (агенты, csi-node, …):
gh workflow run build.yaml -R extoor/openebs-mayastor-arm64 -f tag=v2.12.2 -f repos=mayastor-control-plane
gh run watch -R extoor/openebs-mayastor-arm64 <run-id>
```

Задания:

- `setup` — проверяет входные параметры, строит матрицу (`repos`, по умолчанию все три);
- `build` — репозитории × 2 архитектуры; публикует `ghcr.io/extoor/openebs/mayastor-<имя>:<тег>-<arch>`. Падает,
  если не собрано ни одного образа `openebs/*:<тег>`;
- `merge` — собирает `ghcr.io/extoor/openebs/mayastor-<имя>:<тег>` из обеих архитектур; падает, если две сборки дали
  разные наборы образов или в склеенном теге нет `linux/amd64` или `linux/arm64`.

Проверить результат:

```bash
docker buildx imagetools inspect ghcr.io/extoor/openebs/mayastor-io-engine:v2.12.2   # linux/amd64 + linux/arm64
```

## Использование

Values Helm для чарта `openebs/openebs` (проверено на 4.6.2 через `helm template`):

```yaml
mayastor:
  image:
    registry: ghcr.io/extoor
    repo: openebs          # чарт добавит mayastor-<имя>:<тег Mayastor из чарта>
    repoTags:
      controlPlane: v2.12.2-hostid   # пропатченный control plane (см. выше)
  # Чарт привязывает Mayastor к нодам amd64. Значение null удаляет ключ; `{}` сольётся с ним и ключ останется.
  nodeSelector:
    kubernetes.io/arch: null
  io_engine:
    nodeSelector:
      kubernetes.io/arch: null   # "openebs.io/engine: mayastor" остаётся
```

В OpenEBS 4.6.2 все сторонние образы чарта (etcd, NATS, Loki, Alloy, сайдкары CSI, вспомогательные образы
OpenEBS) мультиархитектурные, поэтому старые замены для etcd и `os-shell` больше не нужны. Не задавайте
`mayastor.csi.image`: это реестр сайдкаров CSI upstream (`registry.k8s.io/sig-storage`), а не образов Mayastor.
