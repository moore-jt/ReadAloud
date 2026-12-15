#!/usr/bin/env bash
# Fetches FluidAudio into Vendor/ without its NemoTextProcessing binary. The
# Kokoro package declares a target with the same name, and SwiftPM refuses to
# resolve both. Phonon does not use it.
set -euo pipefail

commit=a4a2679591e9c9c2fa73c417f60c5cdc1930bdfb # v0.18.7
dir=${1:-Vendor/FluidAudio}

rm -rf "$dir"
git clone --quiet --config core.autocrlf=false --depth 1 --branch v0.18.7 https://github.com/FluidInference/FluidAudio.git "$dir"
test "$(git -C "$dir" rev-parse HEAD)" = "$commit"

# The other manifest is for newer Swift and declares the same target.
rm "$dir/Package@swift-6.2.swift"
perl -0pi -e 's/\n[^\n]*\.target\(name: "NemoTextProcessing"[^\n]*//; s/\n[ \t]*\.binaryTarget\(\s*name: "NemoTextProcessing".*?checksum:\s*"[0-9a-f]+"\s*\),//s' "$dir/Package.swift"
# Kokoro's copy of the module is still visible to the compiler, but is an older
# version, so FluidAudio must not pick it up.
grep -rl 'canImport(CNemoTextProcessing)' "$dir/Sources" | xargs perl -pi -e 's/canImport\(CNemoTextProcessing\)/false/g'

# Fail here, not in the Xcode build, if a new version changes the wording.
! grep -q 'name: "NemoTextProcessing"' "$dir/Package.swift"
! grep -rq 'canImport(CNemoTextProcessing)' "$dir/Sources"
