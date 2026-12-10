#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
mkdir -p dist
ditto skills/vorkurs packaging/vorkurs/skills/vorkurs
configuration="${VORKURS_CONFIGURATION:-$(/usr/bin/ruby -ryaml -e 'puts YAML.safe_load(File.read(ARGV[0])).fetch("configuration")' Config/build.yaml)}"
app_path="work/DerivedData/Build/Products/$configuration/Vorkurs.app"
codesign --verify --deep --strict "$app_path"
ditto -c -k --norsrc --keepParent "$app_path" dist/Vorkurs-development-app.zip
ditto -c -k --norsrc --keepParent packaging/vorkurs dist/Vorkurs-ChatGPT-skill.zip
ditto -c -k --norsrc --keepParent skills/vorkurs dist/Vorkurs-skill-folder.zip
