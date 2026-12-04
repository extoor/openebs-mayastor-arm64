[English](README.md) | **Русский**

# Сборка мультиархитектурных образов OpenEBS Mayastor

Workflow GitHub Actions, который собирает образы OpenEBS Mayastor для `linux/amd64` и `linux/arm64` и публикует их как
мультиархитектурные. Upstream публикует только amd64.

Код upstream не меняется: workflow берёт `openebs/mayastor`, `openebs/mayastor-extensions` и
`openebs/mayastor-control-plane` на одном git-теге и запускает их собственный `./scripts/release.sh` (Nix) нативно на
раннере amd64 и на раннере arm64, потом склеивает две сборки в один мультиархитектурный тег.

Форк [dzervas/openebs-mayastor-arm64](https://github.com/dzervas/openebs-mayastor-arm64).

> [!NOTE]
> При сборке `mayastor` на раннере arm64 применяется один маленький патч (`--with-crypto` для SPDK), см.
> https://github.com/openebs/openebs/issues/3789#issuecomment-3056414733. Если upstream изменит эту строку, задание
> упадёт.

## Сборка

Тег Mayastor выбирается по чарту OpenEBS: версия зависимости `mayastor` в его `Chart.yaml`
(OpenEBS 4.6.2 → Mayastor `v2.12.2`).

```bash
gh workflow run build.yaml -R extoor/openebs-mayastor-arm64 -f tag=v2.12.2
gh run watch -R extoor/openebs-mayastor-arm64 <run-id>
```

Задания:

- `build` — 3 репозитория × 2 архитектуры; публикует `ghcr.io/extoor/openebs/mayastor-<имя>:<тег>-<arch>`. Падает,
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
