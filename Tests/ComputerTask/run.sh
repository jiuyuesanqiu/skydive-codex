#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
folder=$(mktemp -d)
trap 'rm -f "$folder/test"; rmdir "$folder"' EXIT
swiftc Examples/SharedBrand/SessionNote.swift Examples/CellUseDemo/ComputerTask.swift Tests/ComputerTask/main.swift -o "$folder/test"
"$folder/test"
