[English](README.md) | **Українська** | [Русский](README.ru.md)

# Збірка мультиархітектурних образів OpenEBS Mayastor

Workflow GitHub Actions, який збирає образи OpenEBS Mayastor для `linux/amd64` і `linux/arm64` та публікує їх як
мультиархітектурні. Upstream публікує лише amd64.

Окрім патчів нижче (два патчі коду та, у наших перезбірках `-rN`, новіші Rust-залежності через відомі вразливості), код upstream не змінюється: workflow бере `openebs/mayastor`, `openebs/mayastor-extensions` і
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

### Оновлення Rust-залежностей заради безпеки (суфікс тегу `-r2` і далі)

В upstream v2.12.2 є крейти з відомими вразливостями рівня HIGH: `rustls-webpki` нижче 0.103.13
([GHSA-82j2-j2ch-gfr8](https://github.com/advisories/GHSA-82j2-j2ch-gfr8), його тягнуть `async-nats` 0.37, `rustls` 0.23.19 і
функція `rustls-0_21` в `actix-web`) та `openssl` нижче 0.10.79 (`obs-callhome`). З параметром `revision` (`r2`) перед
збіркою в кожному репозиторії запускається [patches/security-deps.sh](patches/security-deps.sh): `async-nats` 0.50
(найновіша, що збирається тулчейном релізу, stable 1.88.0), `actix-web` без `rustls-0_21` (TLS через нього ніхто не
віддає), потім сумісні за semver оновлення `rustls`, `rustls-webpki`, `openssl`, `openssl-sys` у `Cargo.lock`. Падає,
якщо лишилася стара версія. Теги: `<тег>-r2`, `<тег>-hostid-r2`.

Кожен зібраний образ перевіряється trivy до будь-якого пушу: одна вразливість HIGH або CRITICAL — і завдання падає.
Образи, які chart не використовує, не перевіряються і не публікуються (`UNUSED_IMAGES` у workflow):
`mayastor-upgrade-job`, у його helm / yq з nixpkgs невиправлені вразливості Go, і телеметрія call-home
(`mayastor-obs-callhome`, `mayastor-obs-callhome-stats`). У значеннях chart телеметрію треба вимкнути:
`global.analytics.enabled: false`.

## Збірка

Тег Mayastor обирається за чартом OpenEBS: версія залежності `mayastor` у його `Chart.yaml`
(OpenEBS 4.6.2 → Mayastor `v2.12.2`).

```bash
gh workflow run build.yaml -R extoor/openebs-mayastor-arm64 -f tag=v2.12.2
# лише пропатчений control plane (агенти, csi-node, …):
gh workflow run build.yaml -R extoor/openebs-mayastor-arm64 -f tag=v2.12.2 -f repos=mayastor-control-plane
# revision: за замовчуванням r2 (оновлення безпеки, теги v2.12.2-r2 / v2.12.2-hostid-r2); порожньо — залежності upstream
gh workflow run build.yaml -R extoor/openebs-mayastor-arm64 -f tag=v2.12.2 -f revision=
gh run watch -R extoor/openebs-mayastor-arm64 <run-id>
```

Завдання:

- `setup` — перевіряє вхідні параметри, будує матрицю (`repos`, за замовчуванням усі три);
- `build` — репозиторії × 2 архітектури; патчить, збирає, перевіряє кожен образ trivy (падає на HIGH / CRITICAL), потім публікує `ghcr.io/extoor/openebs/mayastor-<ім'я>:<тег>-<arch>`. Падає,
  якщо не зібрано жодного образу `openebs/*:<тег>`;
- `merge` — збирає `ghcr.io/extoor/openebs/mayastor-<ім'я>:<тег>` з обох архітектур; падає, якщо дві збірки дали
  різні набори образів або в склеєному тезі немає `linux/amd64` чи `linux/arm64`.

Перевірити результат:

```bash
docker buildx imagetools inspect ghcr.io/extoor/openebs/mayastor-io-engine:v2.12.2   # linux/amd64 + linux/arm64
```

## Стеження за upstream

[upstream-watch.yaml](.github/workflows/upstream-watch.yaml) запускається щодня і червоніє, коли є що робити: новий
випуск `openebs/mayastor`, образи arm64 в upstream, закрито `openebs/mayastor#2100` (hostid) або нова вразливість
HIGH / CRITICAL в одному з наших образів (обидві архітектури; список — `OURS` у workflow, оновлювати з кожною
перезбіркою). Що робити — написано в зведенні запуску.

## Використання

Values Helm для чарта `openebs/openebs` (перевірено на 4.6.2 через `helm template`):

```yaml
mayastor:
  image:
    registry: ghcr.io/extoor
    repo: openebs          # чарт додасть mayastor-<ім'я>:<тег Mayastor з чарта>
    repoTags:
      controlPlane: v2.12.2-hostid-r2   # пропатчений control plane (див. вище)
      dataPlane: v2.12.2-r2             # io-engine
      extensions: v2.12.2-r2            # metrics exporter, call-home, eventing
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
