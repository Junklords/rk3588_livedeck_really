# Tools

- `gt9110-readonly-export.sh` — read-only GT9110 configuration exporter
- `gt9110-restore-config.sh` — guarded GT9110 NVRAM restore helper

The restore tool is intentionally dangerous and requires explicit
confirmation. Always export and verify the current controller configuration
before writing.
