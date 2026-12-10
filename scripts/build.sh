#!/bin/zsh
set -euo pipefail
project_root="${0:A:h:h}"
cd "$project_root"
build_configuration="${VORKURS_CONFIGURATION:-$(/usr/bin/ruby -ryaml -e 'puts YAML.safe_load(File.read(ARGV[0])).fetch("configuration")' Config/build.yaml)}"
build_scheme="${VORKURS_SCHEME:-$(/usr/bin/ruby -ryaml -e 'puts YAML.safe_load(File.read(ARGV[0])).fetch("scheme")' Config/build.yaml)}"
xcodebuild -project Vorkurs.xcodeproj -scheme "$build_scheme" -configuration "$build_configuration" -derivedDataPath work/DerivedData -clonedSourcePackagesDirPath Packages/VorkursCore/.build -skipPackageUpdates build
