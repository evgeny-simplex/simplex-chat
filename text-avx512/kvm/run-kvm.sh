#!/bin/bash
# usage: text-avx512/kvm/run-kvm.sh <text commit>
# Boots the runner's kernel in KVM (-cpu host) with an initramfs of static probes, once per kernel parameter.
set -euxo pipefail
TEXT_REF=$1
T=$PWD/text-avx512
W=$PWD/k
mkdir -p "$W/root"
cd "$W"

grep -m1 'model name' /proc/cpuinfo
grep -m1 flags /proc/cpuinfo | tr ' ' '\n' | grep -E '^avx512(f|bw|vl)$' | tr '\n' ' '
echo
uname -r

git clone -q https://github.com/haskell/text.git base
git -C base checkout -q "$TEXT_REF"
cp -a base patched
git -C patched apply "$T/avx512-os.patch"
gcc --version | head -1
for v in base patched; do
  gcc -O2 -static -o "root/probe-$v" "$T/probe.c" "$v/cbits/measure_off.c"
done
gcc -O2 -static -o root/init "$T/kvm/init.c"
(cd root && find . | cpio -o -H newc --quiet) > initrd.cpio
sudo cp "/boot/vmlinuz-$(uname -r)" vmlinuz
sudo chmod 644 vmlinuz
sudo chmod 666 /dev/kvm

set +x
for p in "" "clearcpuid=avx512f" "noxsave"; do
  echo "=== kernel parameter: ${p:-none}"
  timeout 180 qemu-system-x86_64 -enable-kvm -cpu host -smp 1 -m 1024 -kernel vmlinuz -initrd initrd.cpio \
    -append "console=ttyS0 panic=-1 $p" -nographic -no-reboot -nic none < /dev/null \
    | tr -d '\r' | grep -a -E 'x86/fpu: (Enabled|x87)|clearcpuid|Unknown kernel command line|^init:|^cpuid\.|^has_avx512|^measure_off' || true
done
