#!/bin/bash
# Compiles the tests and runs them side by side. Uses private files and virtual disks only.
set -u
cd "$(dirname "$0")/.."
mkdir -p build/logs; rm -f build/logs/*
[ -e build/Tools ] || ln -s ../Tools build/Tools
[ -e build/Resources ] || ln -s ../Resources build/Resources
swiftc -swift-version 5 -parse-as-library Sources/Engine/*.swift $(ls Sources/App/*.swift | grep -v Main.swift) Tests/AppTest.swift -o build/AppTest 2> build/logs/AppTest.build &
for t in EngineTest WriteTest LabelTest BootTest; do
    swiftc -swift-version 5 -parse-as-library Sources/Engine/*.swift Tests/$t.swift -o build/$t 2> build/logs/$t.build &
done
wait
cd build
go() { name=$1; shift; ( "$@" > "logs/$name.log" 2>&1; echo $? > "logs/$name.code" ) & }
go setup ./EngineTest setup; go inspect ./EngineTest inspect; go files ./EngineTest files
go words ./EngineTest words; go download ./EngineTest download; go app ./AppTest
go write ./WriteTest; go label ./LabelTest
for m in winnt winfat linux ext2 ext3 ext4 UDF NTFS; do go "disk-$m" ./EngineTest disks $m; done
wait
for m in blank blank-bios dos device syslinux; do go "boot-$m" ./BootTest $m; done
wait
bad=0
for c in logs/*.code; do n=$(basename "$c" .code); if [ "$(cat "$c")" = 0 ]; then echo "PASS $n"; else echo "FAIL $n"; tail -4 "logs/$n.log"; bad=1; fi; done
exit $bad
