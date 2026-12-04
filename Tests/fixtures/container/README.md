# container fixtures

These files were written by hand from Apple's documentation for `container` 1.7.1. They are **unverified**: the real CLI was not installed when they were written.

Replace them with real recordings once `container` is installed:

```sh
Scripts/record-container-fixtures.sh
```

| File | Command |
|---|---|
| `version.txt` | `container --version` |
| `system-version.json` | `container system version --format json` |
| `system-status.json` | `container system status --format json` |
| `ls.json` | `container list --all --format json` |
| `inspect.json` | `container inspect <name>` |

After recording, run `./Tests/run.sh`: the `environment` suite decodes these files and must still pass. If a shape changed, update `ContainerJSON` in `Heka/Services/ContainerEngine.swift`.
