# Contributing to SlopOps

SlopOps uses a **local-first CI and release workflow** — all verification, packaging, checksum generation, and secret scanning happen locally rather than on GitHub Actions.

## Local CI

Run the full verification suite from the repository root:

```bash
./scripts/ci-local.sh
```

Require every optional local check (fails if `omarchy`, Qt6 `qmllint`, `node`, or `quickshell` + Omarchy `shell/` is absent; `gitleaks` already fails closed by default, and `--strict` also forbids `--skip-gitleaks`):

```bash
./scripts/ci-local.sh --strict
```

Optionally, when invoked through a local `fleet-ci` runner, `run-ci.sh` auto-discovers `scripts/ci-local.sh` directly (no `--script` flag needed) and forwards `FLEET_CI_STRICT=1`:

```bash
FLEET_CI_STRICT=1 ~/Projects/fleet-ci/run-ci.sh --no-pull ~/Projects/slopops
```

### What `scripts/ci-local.sh` checks

1. **Release tag parity** *(optional, `--check-tag vX.Y.Z`)*: verifies the tag matches `v<manifest.json version>`.
2. **Zero symlinks**: ensures no symlinks exist anywhere outside `.git` (required by Omarchy plugin validation).
3. **Bash syntax**: runs `bash -n` on every `.sh` file and `#!...bash` script, plus `shellcheck` if installed (set `SLOPOPS_SHELLCHECK_STRICT=1` to fail on warnings).
4. **Python syntax**: runs `python3 -B -m py_compile` on every `.py` file and `#!...python3` script (including `scripts/t3envs`) using an isolated temporary `PYTHONPYCACHEPREFIX`.
5. **Omarchy plugin validation**: runs `omarchy plugin validate` when `omarchy` is installed.
6. **Qt6 QML syntax lint**: locates Qt6 `qmllint` (`qmllint-qt6`, `qmllint6`, `/usr/lib/qt6/bin/qmllint`, `/usr/lib64/qt6/bin/qmllint`, or `qmllint` >= 6.x; ignores Qt5 `qmllint 1.0`) and checks all `.qml` files for syntax errors.
7. **Unit & runtime test suite**: discovers `tests/test_*.py` and runs multi-class suites concurrently across isolated worker processes (`PYTHONDONTWRITEBYTECODE=1`, without leaking `PYTHONPATH`). Automatically sets `SLOPOPS_REQUIRE_NODE=1` when `node` is installed and `SLOPOPS_REQUIRE_QUICKSHELL=1` when both `quickshell` and an Omarchy `shell/` directory are present.
8. **Offline R2 CI self-test**: runs `tests/test-ci-local.sh` against isolated synthetic fixtures to verify `scripts/ci-local.sh` fail-closed invariants (skipped only if `--skip-gitleaks` is set and `gitleaks` is absent).
9. **Secret scanning (fail-closed by default)**: rejects `.gitleaks.toml` / `.gitleaksignore` overrides anywhere in the repository or git index (both preflight and post-test), fails closed if `gitleaks` is absent (unless `--skip-gitleaks` / `SLOPOPS_CI_SKIP_GITLEAKS=1` is passed outside `--strict` mode), and runs hardened `gitleaks git` (HEAD history + staged changes) plus dual-`dir_fd` `O_NOFOLLOW | O_NONBLOCK` `copy_for_scan_batch` staged `gitleaks dir --max-archive-depth 2` with `--redact --ignore-gitleaks-allow` and an empty ignore file (`GITLEAKS_CONFIG` / `GITLEAKS_CONFIG_TOML` unset).

Run `./scripts/ci-local.sh --help` for all CLI flags and environment overrides.

### Running targeted tests

```bash
# Single test class or method:
PYTHONDONTWRITEBYTECODE=1 python3 -B -m unittest tests.test_slopops.TestParityAndQmlSafety -v

# Live Omarchy reload check after editing QML/scripts:
./install.sh --no-enable
omarchy plugin validate ~/.config/omarchy/plugins/slopops
```

## Pre-Commit & Security Hygiene

Before committing changes:

- Run `./scripts/ci-local.sh` (or `--strict` on a machine with Omarchy, Qt6 `qmllint`, Node, Quickshell, and `gitleaks`).
- Confirm `git config user.name` and `git config user.email` are accurate.
- Scan staged changes for secrets before every commit:

```bash
empty_ignore="$(mktemp)"
trap 'rm -f "$empty_ignore"' EXIT
env -u GITLEAKS_CONFIG -u GITLEAKS_CONFIG_TOML \
  gitleaks git --staged --redact --no-banner --ignore-gitleaks-allow --gitleaks-ignore-path "$empty_ignore"
```

- Never commit real credentials (`secrets.env`, `t3-mcp-token`, tokens, or private keys) or add symlinks anywhere in the repository.
- Do not add or edit workflow files under `.github/workflows/` — CI runs locally via `scripts/ci-local.sh`.

## Maintainer Release Procedure

All releases are verified, packaged, checksummed, and published locally using `git` and the GitHub CLI (`gh`).

### 1. Version parity bump

Update the version consistently across:

- `manifest.json` (`"version": "X.Y.Z"`)
- `scripts/_http.py` (`USER_AGENT = "slopops/X.Y.Z"`)
- `scripts/t3envs` (`clientInfo` version strings)
- `README.md` (Option C `VERSION=vX.Y.Z` release archive snippet)
- `drafts/vX.Y.Z-release-notes.md` and `drafts/vX.Y.Z-publish-checklist.md`

### 2. Verify clean tree & local CI

```bash
test -z "$(git status --porcelain)"
./scripts/ci-local.sh --strict --check-tag vX.Y.Z
```

### 3. Create and push an annotated tag

```bash
VERSION="vX.Y.Z"
git tag -a "$VERSION" -m "slopops $VERSION"
git push origin master
git push origin "refs/tags/$VERSION"
```

### 4. Package a deterministic release archive from the tag

Always package directly from the git tag (`git archive`), never from an unverified working tree, so untracked files or local secrets can never enter an archive:

```bash
VERSION="vX.Y.Z"
OUT_DIR="$PWD/dist"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

mkdir -p "$OUT_DIR" "$STAGE/raw" "$STAGE/pkg/slopops-${VERSION}"
git archive "$VERSION" | tar -x -C "$STAGE/raw"

# Copy runtime and installer files only (matches install.sh runtime parity)
for f in manifest.json Ops.qml lib.js LICENSE README.md secrets.env.example install.sh uninstall.sh; do
  cp -P "$STAGE/raw/$f" "$STAGE/pkg/slopops-${VERSION}/$f"
done
mkdir -p "$STAGE/pkg/slopops-${VERSION}/bits" "$STAGE/pkg/slopops-${VERSION}/tabs" "$STAGE/pkg/slopops-${VERSION}/scripts"
cp -P "$STAGE/raw"/bits/*.qml "$STAGE/pkg/slopops-${VERSION}/bits/"
cp -P "$STAGE/raw"/tabs/*.qml "$STAGE/pkg/slopops-${VERSION}/tabs/"
for f in "$STAGE/raw"/scripts/*; do
  base="$(basename "$f")"
  case "$base" in
    __pycache__|*.pyc|*.pyo|*.env|t3-mcp-token|ci-local.sh) continue ;;
  esac
  [[ -f "$f" && ! -L "$f" ]] || continue
  cp -P "$f" "$STAGE/pkg/slopops-${VERSION}/scripts/$base"
done

# Normalize permissions deterministically
find "$STAGE/pkg/slopops-${VERSION}" -type d -exec chmod 0755 {} +
find "$STAGE/pkg/slopops-${VERSION}" -type f -exec chmod 0644 {} +
chmod 0755 "$STAGE/pkg/slopops-${VERSION}/install.sh" "$STAGE/pkg/slopops-${VERSION}/uninstall.sh"
for f in "$STAGE/pkg/slopops-${VERSION}"/scripts/*; do
  base="$(basename "$f")"
  [[ "$base" == _* ]] || chmod 0755 "$f"
done

TAG_EPOCH="$(git log -1 --format=%ct "$VERSION")"
LC_ALL=C tar --format=gnu --sort=name --owner=0 --group=0 --numeric-owner \
  --no-acls --no-xattrs --no-selinux --mtime="@${TAG_EPOCH}" \
  -cf - -C "$STAGE/pkg" "slopops-${VERSION}" | gzip -n > "$OUT_DIR/slopops-${VERSION}.tar.gz"

(
  cd "$OUT_DIR"
  LC_ALL=C sha256sum "slopops-${VERSION}.tar.gz" > SHA256SUMS
  sha256sum -c --strict -- SHA256SUMS
)
```

### 5. Verify the archive before publishing

```bash
VERIFY="$(mktemp -d)"
trap 'rm -rf "$VERIFY"' EXIT
empty_ignore="$VERIFY/empty-ignore"
: > "$empty_ignore"

# Confirm only regular files and directories under slopops-vX.Y.Z/ (no symlinks)
tar -tvzf "dist/slopops-${VERSION}.tar.gz"
tar --no-same-owner --no-same-permissions -xzf "dist/slopops-${VERSION}.tar.gz" -C "$VERIFY"

# Secret scan + Omarchy plugin validation
env -u GITLEAKS_CONFIG -u GITLEAKS_CONFIG_TOML \
  gitleaks dir --redact --verbose --no-banner --ignore-gitleaks-allow --gitleaks-ignore-path "$empty_ignore" -- "$VERIFY/slopops-${VERSION}"
omarchy plugin validate "$VERIFY/slopops-${VERSION}"

# Fully isolated install & uninstall smoke test
mkdir -p "$VERIFY/home" "$VERIFY/xdg"
HOME="$VERIFY/home" XDG_CONFIG_HOME="$VERIFY/xdg" SLOPOPS_PLUGIN_DIR="$VERIFY/plugins/slopops" \
  bash "$VERIFY/slopops-${VERSION}/install.sh" --no-enable
omarchy plugin validate "$VERIFY/plugins/slopops"
HOME="$VERIFY/home" XDG_CONFIG_HOME="$VERIFY/xdg" SLOPOPS_PLUGIN_DIR="$VERIFY/plugins/slopops" \
  bash "$VERIFY/slopops-${VERSION}/uninstall.sh" --purge
```

### 6. Publish and verify GitHub Release assets

You can optionally run a local-only dry run first with `fleet-ci`'s `release-local.sh` (which verifies author/tagger identity, scans git history + archive contents via `gitleaks dir --max-archive-depth 2` while allowing clean `secrets.env.example` templates, and generates and validates a staged `SHA256SUMS` without tagging or calling GitHub):

```bash
~/Projects/fleet-ci/release-local.sh --dry-run --repo-dir . "$VERSION" "dist/slopops-${VERSION}.tar.gz"
```

Create a new release (or upload assets to an existing release with `gh release upload`):

```bash
gh release create "$VERSION" \
  --repo michaelmonetized/slopops \
  --verify-tag \
  --title "SlopOps ${VERSION}" \
  --notes-file "drafts/${VERSION}-release-notes.md" \
  "dist/slopops-${VERSION}.tar.gz" \
  dist/SHA256SUMS
```

After uploading, download the published assets into a clean temporary directory and verify `SHA256SUMS` matches byte-for-byte:

```bash
POST_VERIFY="$(mktemp -d)"
trap 'rm -rf "$POST_VERIFY"' EXIT
gh release download "$VERSION" --repo michaelmonetized/slopops -D "$POST_VERIFY"
(cd "$POST_VERIFY" && sha256sum -c --strict -- SHA256SUMS)
cmp -s dist/SHA256SUMS "$POST_VERIFY/SHA256SUMS"
```

Keep `dist/` untracked (listed in `.gitignore`) and remove local staging artifacts once verified.
