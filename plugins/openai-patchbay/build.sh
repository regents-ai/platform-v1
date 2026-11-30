#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
OUT_DIR="$DIR/dist"
mkdir -p "$OUT_DIR"

python3 - "$DIR" <<'PY'
import json, pathlib, sys

root = pathlib.Path(sys.argv[1])
plugin = json.loads((root / "plugin.json").read_text())
mcp = json.loads((root / "mcp.json").read_text())

assert plugin["name"] == "patchbay"
assert plugin["homepage"] == "https://regents.sh/patchbay/app"
assert plugin["extensions"]["com.openai"]["review"]["commerce"] is False
server = mcp["mcpServers"]["patchbay"]
assert server["url"] == "https://regents.sh/patchbay/chatgpt/mcp"
assert server["extensions"]["com.openai"]["auth"]["type"] == "mixed"
assert server["extensions"]["com.openai"]["auth"]["resource"] == "https://regents.sh/mcp"
print(f"Validated OpenAI Patchbay plugin v{plugin['version']} -> {server['url']}")
PY

VERSION="$(python3 -c "import json; print(json.load(open('$DIR/plugin.json'))['version'])")"
ZIP_PATH="$OUT_DIR/patchbay-chatgpt-plugin-${VERSION}.zip"
rm -f "$ZIP_PATH"

(
  cd "$DIR"
  find plugin.json mcp.json assets skills -type f | LC_ALL=C sort | zip -X -q "$ZIP_PATH" -@
)

shasum -a 256 "$ZIP_PATH"
