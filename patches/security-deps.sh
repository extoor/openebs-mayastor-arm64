#!/usr/bin/env bash
# Security updates of the Rust dependencies of a Mayastor repository, run in its checkout (with submodules)
# before the image build. The nix build reads Cargo.lock (importCargoLock), so the new lock is what gets built.
#
#   async-nats 0.37 -> 0.50: 0.37 pins rustls-webpki 0.102, and GHSA-82j2-j2ch-gfr8 (HIGH) is fixed only in
#     rustls-webpki 0.103.13. 0.50 is the newest release that builds with the toolchain of the release images
#     (stable 1.88.0; 0.51+ need 1.89); jetstream became a feature, so it is asked for where default features are off.
#   actix-web without "rustls-0_21": nothing in mayastor-extensions serves TLS through actix, and that feature
#     pulled rustls 0.21 with rustls-webpki 0.101.
#   rustls 0.23.x latest: 0.23.19 (kube-client, hyper-rustls) still uses rustls-webpki 0.102.
#   openssl 0.10.79+: CVE-2026-41676, -41678, -41681, -41898, -42327 (HIGH).
#
# Fails if Cargo.lock still has a vulnerable version afterwards. Remove a rule once upstream has it.
set -euo pipefail

toolchain=1.88.0
rustup toolchain install "$toolchain" --profile minimal >/dev/null
cargo() { command cargo "+$toolchain" "$@"; }
# resolve to versions that build with $toolchain
export CARGO_RESOLVER_INCOMPATIBLE_RUST_VERSIONS=fallback

mapfile -t manifests < <(git ls-files --recurse-submodules '*Cargo.toml')
changed=0
for f in "${manifests[@]}"; do
	before=$(sha256sum "$f")
	sed -i -E \
		-e 's/^async-nats = \{ version = "0\.37\.0", default-features = false \}$/async-nats = { version = "0.50.0", default-features = false, features = ["jetstream"] }/' \
		-e 's/^async-nats = "0\.37\.0"$/async-nats = "0.50.0"/' \
		-e 's/^actix-web = \{ version = "4\.9\.0", features = \["rustls-0_21"\] \}$/actix-web = { version = "4.9.0" }/' \
		"$f"
	if [ "$before" != "$(sha256sum "$f")" ]; then
		echo "patched: $f"
		changed=$((changed + 1))
	fi
done
echo "manifests changed: $changed"

# every version of a crate in Cargo.lock
versions() { awk -v c="\"$1\"" '$1 == "name" && $3 == c {getline; gsub(/"/, "", $3); print $3}' Cargo.lock; }

# re-resolve what the manifests changed, then semver-compatible updates of every version in the lock
# (rustls 0.23.19 still pins rustls-webpki 0.102; later 0.23.x use 0.103)
cargo metadata --format-version 1 >/dev/null
for crate in rustls rustls-webpki openssl openssl-sys; do
	for v in $(versions "$crate"); do
		cargo update -p "$crate@$v"
	done
done
# fail when a version is below the first fixed one
check() {
	local crate=$1 fixed=$2 v bad=0
	for v in $(versions "$crate"); do
		if [ "$(printf '%s\n%s\n' "$v" "$fixed" | sort -V | head -n 1)" != "$fixed" ]; then
			echo "::error::$crate $v is below $fixed"
			bad=1
		fi
	done
	echo "$crate: $(versions "$crate" | tr '\n' ' ')"
	return "$bad"
}
rc=0
check rustls-webpki 0.103.13 || rc=1
check openssl 0.10.79 || rc=1
exit "$rc"
