#!/usr/bin/env sh
set -eu

tag="$1"
arch="$2"

REPO_NAME="simplex-chat"
REPO="https://github.com/${3:-evgeny-simplex}/${REPO_NAME}"

IMAGE_NAME='sx-local-android'
CONTAINER_NAME='sx-builder-android'
DOCKER_PATH_PROJECT='/project'
DOCKER_PATH_VERIFY='/verify'

export DOCKER_BUILDKIT=1

INIT_DIR="$PWD"
TEMPDIR="$(mktemp -d)"

SUFFIX_BUILT='built'

setup_git() {
  workdir="$1"
  name="$2"

  git -C "$workdir" clone "${REPO}.git" "$name"
}

checkout_git() {
  git_dir="$1"
  tag="$2"

  git -C "$git_dir" reset --hard
  git -C "$git_dir" clean -dfx
  git -C "$git_dir" checkout "$tag"
  git -C "$git_dir" submodule update --init --recursive
}

print_vercode() {
  build_dir="$1"
  awk -F'=' '/android.version_code=/ {print $2}' "${build_dir}/apps/multiplatform/gradle.properties"
}

setup_container() {
  dir_git="$1"
  dir_apk="$2"

  docker build \
    --no-cache \
    -f "${dir_git}/Dockerfile.build" \
    -t "${IMAGE_NAME}" \
    --build-arg=USER_UID="$(id -u)" \
    --build-arg=USER_GID="$(id -g)" \
    .

  docker run -t -d \
    --name "${CONTAINER_NAME}" \
    --device /dev/fuse \
    --cap-add SYS_ADMIN \
    --security-opt apparmor:unconfined \
    --security-opt seccomp:unconfined \
    -v "${dir_git}:${DOCKER_PATH_PROJECT}" \
    -v "${dir_apk}:${DOCKER_PATH_VERIFY}" \
    "${IMAGE_NAME}"
}

use_hydra_cache() {
  docker exec -i "${CONTAINER_NAME}" sh << 'EOF'
mkdir -p "$HOME/.config/nix"
printf '%s\n' \
  'extra-substituters = https://cache.zw3rk.com https://cache.iog.io' \
  'extra-trusted-public-keys = loony-tools:pr9m4BkM/5/eSTZlkQyRt57Jz7OMBxNSUiMC4FkcNfk= hydra.iohk.io:f/Ea+s+dFdN+3Y/G+FDgSq+a5NEWhJGzdjvKNGv0/EQ=' \
  > "$HOME/.config/nix/nix.conf"
cat "$HOME/.config/nix/nix.conf"
EOF
}

build_apk() {
  arch="$1"
  vercode="$2"

  apk_out="simplex-${arch}.apk.${SUFFIX_BUILT}"

  docker exec -i "${CONTAINER_NAME}" sh << EOF
cd $DOCKER_PATH_PROJECT/apps/multiplatform
./gradlew
EOF

  docker exec -i "${CONTAINER_NAME}" sh << EOF
GRADLE_BIN=\$(find \$HOME/.gradle/wrapper/dists -name "gradle" -type f -executable 2>/dev/null | head -1)
GRADLE_DIR=\$(dirname "\$GRADLE_BIN")
export PATH="\$GRADLE_DIR:\$PATH"

ARCHES="$arch" ./scripts/android/build-android.sh -gs "$vercode" || ARCHES="$arch" ./scripts/android/build-android.sh -gs "$vercode"

APK_FILE=\$(find . -maxdepth 1 -type f -name '*.apk')

mv "\$APK_FILE" $DOCKER_PATH_VERIFY/$apk_out
EOF
}

build_directory="${TEMPDIR}/${REPO_NAME}"
final_directory="$INIT_DIR/${tag}-${REPO_NAME}"
apk_directory="${final_directory}/android"

mkdir -p "${apk_directory}"

setup_git "$TEMPDIR" "$REPO_NAME"
checkout_git "$build_directory" "$tag"

setup_container "$build_directory" "$apk_directory"
printf 'pid_max in the container: %s\n' "$(docker exec "${CONTAINER_NAME}" cat /proc/sys/kernel/pid_max)"
use_hydra_cache

case "$arch" in
  armv7a)
    if git -C "$build_directory" rev-parse -q --verify "refs/tags/${tag}-armv7a" > /dev/null; then
      build_tag="${tag}-armv7a"
    else
      build_tag="${tag}"
    fi
    ;;
  aarch64)
    build_tag="${tag}"
    ;;
  *)
    printf 'Unknown architecture: %s\n' "$arch"
    exit 1
esac

checkout_git "$build_directory" "$build_tag"
vercode=$(print_vercode "$build_directory")
printf 'commit %s, version code %s\n' "$(git -C "$build_directory" rev-parse HEAD)" "$vercode"

build_apk "$arch" "$vercode"

docker exec "${CONTAINER_NAME}" sh -c "cd ${DOCKER_PATH_PROJECT} && readlink result && sha256sum result/*.zip && unzip -l result/*.zip && unzip -p result/*.zip libsimplex.so | sha256sum"
mapping="${build_directory}/apps/multiplatform/android/build/outputs/mapping/fossRelease/mapping.txt"
sha256sum "${apk_directory}/simplex-${arch}.apk.${SUFFIX_BUILT}" "$mapping"
gzip -9nc "$mapping" > "${apk_directory}/simplex-${arch}-mapping.txt.gz"
ls -la "${apk_directory}"
df -h /
