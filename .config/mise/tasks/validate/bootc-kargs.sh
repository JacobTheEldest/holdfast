#!/usr/bin/env bash
#MISE description="Validate bootc kargs.d entries define a parseable kargs array"
#MISE sources=["build/helpers/kargs.d/**", "build/10-build.sh"]

set -euxo pipefail

echo "Validating bootc kargs.d entries..."
find build/helpers/kargs.d -type f -print0 | while IFS= read -r -d '' file; do
    echo "::group:: ===$(basename "$file")==="
    python3 - "$file" <<'PYEOF'
import sys, tomllib

path = sys.argv[1]
with open(path, "rb") as f:
    doc = tomllib.load(f)

allowed = {"kargs", "match-architectures"}
unknown = set(doc) - allowed
assert not unknown, (
    f"{path}: unknown top-level keys {sorted(unknown)}; "
    "bootc only reads 'kargs' and 'match-architectures'"
)

kargs = doc.get("kargs")
assert isinstance(kargs, list) and kargs, (
    f"{path}: missing required 'kargs' array — a bare 'karg=value' line is "
    "NOT valid here: it is either unparseable or (accidentally) valid TOML "
    "with no kargs key, and bootc silently ignores it"
)
for arg in kargs:
    assert isinstance(arg, str) and arg, f"{path}: kargs entries must be non-empty strings, got {arg!r}"
    assert not any(c.isspace() for c in arg), f"{path}: karg {arg!r} must not contain whitespace"

if "match-architectures" in doc:
    arches = doc["match-architectures"]
    assert isinstance(arches, list) and arches, f"{path}: 'match-architectures' must be a non-empty array"
    for arch in arches:
        assert isinstance(arch, str) and arch, f"{path}: 'match-architectures' entries must be non-empty strings"
PYEOF
    echo "::endgroup::"
done
echo "All bootc kargs.d entries are valid"
