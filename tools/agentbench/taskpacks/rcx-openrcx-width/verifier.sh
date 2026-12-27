set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
exec bash "$here/../../run-code.sh" "$1" "$here/expect.json"
