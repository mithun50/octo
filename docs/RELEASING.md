# Releasing

Two workflows live in `.github/workflows`.

| Workflow | Runs on | Does |
|---|---|---|
| `ci.yml` | every push to `main` and every pull request | `flutter analyze` and the offline test suite |
| `release.yml` | a `v*` tag, or "Run workflow" by hand | builds signed APKs |

```mermaid
flowchart LR
    T["git tag v2026.12.5<br/>git push origin v2026.12.5"] --> C{"tag equals<br/>pubspec version?"}
    C -- no --> X[fail]
    C -- yes --> K[restore keystore from secrets]
    K --> B["build APKs<br/>arm64-v8a, armeabi-v7a, x86_64, universal"]
    B --> V[verify signature, write SHA256SUMS]
    V --> A[upload workflow artifact]
    A --> R[publish GitHub release with the APKs]
```

## Cut a release

1. Set `version:` in `pubspec.yaml` to the release date as `year.month.day`, for example
   `2026.12.5+1` (no leading zeros), and commit. A tag can be used once, so there is
   one release per day.
2. Tag and push:
   ```bash
   git tag v2026.12.5
   git push origin main v2026.12.5
   ```
3. The release appears under Releases with four APKs and `SHA256SUMS.txt`.

The Android version code is the workflow run number, so it grows with every build.

Running the workflow by hand (Actions, Release, Run workflow) builds the same signed APKs
and keeps them as the `octo-apks` artifact without publishing a release.

## Signing secrets

The workflow needs four repository secrets:

| Secret | Value |
|---|---|
| `OCTO_KEYSTORE_BASE64` | the `.jks` file, base64 encoded |
| `OCTO_KEYSTORE_PASSWORD` | keystore password |
| `OCTO_KEY_ALIAS` | key alias |
| `OCTO_KEY_PASSWORD` | key password |

```bash
base64 -w0 keystore.jks | gh secret set OCTO_KEYSTORE_BASE64
gh secret set OCTO_KEYSTORE_PASSWORD
gh secret set OCTO_KEY_ALIAS
gh secret set OCTO_KEY_PASSWORD
```

The build fails if an APK ends up signed with the debug key. Keep the keystore safe: an
installed app only accepts updates signed with the same key.
