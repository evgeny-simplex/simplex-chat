#!/bin/bash
set -euo pipefail

variant=$1
arch=$2
core=$3
out=$4
seed=5e1f0c2a-7d3b-4f6e-9a81-2c4b6d8e0f13
image=sx-local-android
container=sx-builder-android

src=$PWD
work=$RUNNER_TEMP/apk-work
verify=$work/verify
mkdir -p "$out" "$verify" "$work/context"

vercode=$(awk -F'=' '/android.version_code=/ {print $2}' apps/multiplatform/gradle.properties)
echo "variant $variant, arch $arch, version code $vercode, commit $(git rev-parse HEAD)" | tee "$out/build.txt"

mkdir "$work/core"
tar -C "$work/core" -xzf "$core"
ls -la "$work/core"
(cd "$work/core" && zip -X "$verify/core-$arch.zip" libsimplex.so)
sha256sum "$work/core/libsimplex.so" | tee -a "$out/build.txt"

cat > "$verify/nix" << 'EOF'
#!/bin/sh
set -eu
test "$1" = build
arch=${2##*x86_64-linux.}
arch=${arch%%-android:*}
mkdir -p result
cp "$CORE_ZIP_DIR/core-$arch.zip" "result/pkg-$arch-android-libsimplex.zip"
echo "nix stand-in: result/pkg-$arch-android-libsimplex.zip from the core built by android-emu"
EOF
chmod +x "$verify/nix"

seeded_fs() {
  sudo systemctl stop docker.socket docker containerd
  sudo truncate -s 100G /seeded.img
  sudo mkfs.ext4 -q -F -E hash_seed="$seed" /seeded.img
  sudo mkdir -p /seeded /var/lib/docker /var/lib/containerd
  sudo mount -o loop /seeded.img /seeded
  sudo mkdir -p /seeded/docker /seeded/containerd /seeded/work
  sudo mount --bind /seeded/docker /var/lib/docker
  sudo mount --bind /seeded/containerd /var/lib/containerd
  sudo chown "$USER" /seeded/work
  sudo systemctl start containerd docker
  sudo tune2fs -l "$(findmnt -n -o SOURCE /)" | grep -i "hash seed" | sed 's/^/runner disk: /' | tee -a "$out/build.txt"
  sudo tune2fs -l "$(findmnt -n -o SOURCE /seeded)" | grep -i "hash seed" | sed 's/^/seeded: /' | tee -a "$out/build.txt"
  for dir in "$RUNNER_TEMP" /seeded/work; do
    mkdir "$dir/readdir-order"
    for i in $(seq 1 300); do
      : > "$dir/readdir-order/unit-$i.conf"
    done
    ls -f "$dir/readdir-order" | grep '\.conf$' > "$dir/readdir-order.txt"
  done
  if cmp -s "$RUNNER_TEMP/readdir-order.txt" /seeded/work/readdir-order.txt; then
    echo "readdir order: equal on both file systems" | tee -a "$out/build.txt"
  else
    echo "readdir order: differs between the file systems" | tee -a "$out/build.txt"
  fi
  cp -a "$src" /seeded/work/src
  src=/seeded/work/src
}

docker_build() {
  local cpus=()
  if [ "$variant" = b ]; then
    cpus=(--cpuset-cpus 0-1)
  fi
  docker info --format '{{.Driver}} {{.DockerRootDir}} {{.ServerVersion}}' | tee -a "$out/build.txt"
  docker build \
    --no-cache \
    -f "$src/Dockerfile.build" \
    -t "$image" \
    --build-arg=USER_UID="$(id -u)" \
    --build-arg=USER_GID="$(id -g)" \
    "$work/context"
  docker run -t -d \
    --name "$container" \
    "${cpus[@]}" \
    --device /dev/fuse \
    --cap-add SYS_ADMIN \
    --security-opt apparmor:unconfined \
    --security-opt seccomp:unconfined \
    -v "$src:/project" \
    -v "$verify:/verify" \
    "$image"
  docker exec -i "$container" sh << 'EOF' | tee -a "$out/build.txt"
mkdir -p "$HOME/.nix-profile/etc/profile.d" "$HOME/.nix-profile/bin"
: > "$HOME/.nix-profile/etc/profile.d/nix.sh"
cp /verify/nix "$HOME/.nix-profile/bin/nix"
echo "container nproc: $(nproc)"
java -version 2>&1 | head -n 1
zip -v | sed -n 2p
dpkg-query -W zip zipalign apksigner
EOF
  docker exec -i "$container" sh << EOF
cd /project/apps/multiplatform
./gradlew || ./gradlew
EOF
  docker exec -i "$container" sh << EOF
GRADLE_BIN=\$(find \$HOME/.gradle/wrapper/dists -name "gradle" -type f -executable 2>/dev/null | head -1)
GRADLE_DIR=\$(dirname "\$GRADLE_BIN")
export PATH="\$HOME/.nix-profile/bin:\$GRADLE_DIR:\$PATH"
export CORE_ZIP_DIR=/verify

ARCHES="$arch" ./scripts/android/build-android.sh -gs "$vercode" || ARCHES="$arch" ./scripts/android/build-android.sh -gs "$vercode"

APK_FILE=\$(find . -maxdepth 1 -type f -name '*.apk')

cp "\$APK_FILE" /verify/
EOF
}

runner_build() {
  sudo apt-get update
  sudo apt-get install -y zipalign
  if [ "$variant" = d ]; then
    sudo locale-gen en_US.UTF-8
    export TZ=Pacific/Auckland LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8
    printf 'A\nb\nB\na\n_c\n' | sort | tr '\n' ' ' | sed 's/^/sort order: /' | tee -a "$out/build.txt"
    echo | tee -a "$out/build.txt"
    date | tee -a "$out/build.txt"
  fi
  export JAVA_HOME=$JAVA_HOME_17_X64
  export PATH="$JAVA_HOME/bin:$PATH"
  mkdir -p "$HOME/.nix-profile/etc/profile.d" "$HOME/.nix-profile/bin"
  : > "$HOME/.nix-profile/etc/profile.d/nix.sh"
  cp "$verify/nix" "$HOME/.nix-profile/bin/nix"
  {
    echo "runner nproc: $(nproc)"
    java -version 2>&1 | head -n 1
    zip -v | sed -n 2p
    dpkg-query -W zip zipalign
    echo "ANDROID_HOME=$ANDROID_HOME"
  } | tee -a "$out/build.txt"
  (cd apps/multiplatform && { ./gradlew || ./gradlew; })
  gradle_bin=$(find "$HOME/.gradle/wrapper/dists" -name gradle -type f -executable | head -1)
  export PATH="$HOME/.nix-profile/bin:$(dirname "$gradle_bin"):$PATH"
  export CORE_ZIP_DIR=$verify
  ARCHES="$arch" ./scripts/android/build-android.sh -gs "$vercode" || ARCHES="$arch" ./scripts/android/build-android.sh -gs "$vercode"
  cp ./*.apk "$verify/"
}

started=$SECONDS
case $variant in
  a) docker_build ;;
  b)
    seeded_fs
    docker_build
    findmnt -T /var/lib/docker | tee -a "$out/build.txt"
    findmnt -T /var/lib/containerd | tee -a "$out/build.txt"
    df -h / /seeded | tee -a "$out/build.txt"
    ;;
  c | d) runner_build ;;
esac
echo "built in $(((SECONDS - started) / 60)) min" | tee -a "$out/build.txt"

ls -la "$verify"
cp "$verify"/simplex-chat-*.apk "$out/"
mkdir -p "$out/gradle"
cp "$src"/apps/multiplatform/android/build/outputs/apk/foss/release/*.apk "$out/gradle/"
sha256sum "$out"/simplex-chat-*.apk "$out"/gradle/*.apk | tee -a "$out/build.txt"
unzip -p "$out"/simplex-chat-*.apk "lib/*/libsimplex.so" | sha256sum | sed 's/^/libsimplex.so in the APK: /' | tee -a "$out/build.txt"
