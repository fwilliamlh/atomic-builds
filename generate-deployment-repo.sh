#!/usr/bin/env bash
set -euo pipefail

# Create project directory structure
mkdir -p .github/workflows \
         system_files/etc/tlp.d \
         system_files/etc/systemd/user \
         system_files/usr/local/bin \
         iso-config

echo "Generating Universal B450 and MacBook Atomic Pipeline..."

# 1. Universal Multi-Target Containerfile
cat << 'DOCKERFILE' > Containerfile
ARG TARGET_EDITION=kinoite
FROM ghcr.io/ublue-os/${TARGET_EDITION}-main:latest

COPY system_files/ /

# Layer desktop environments, hardware controls, virtualization, and mobile integration
RUN dnf copr enable -y ryanabx/cosmic-epoch && \
    dnf copr enable -y ilyaz/LACT && \
    dnf copr enable -y zeno/scrcpy && \
    dnf install -y --setopt=install_weak_deps=False \
        cosmic-desktop \
        tlp tlp-rdw thermald mbpfan cpupower-gui lact \
        lm_sensors smartmontools nvme-cli msr-tools \
        refind efibootmgr parted dmg2img \
        libimobiledevice ifuse usbmuxd uxplay gstreamer1-libav gstreamer1-plugins-bad-free \
        android-tools scrcpy waydroid \
        lizardbyte-sunshine \
        podman podman-compose distrobox \
        libvirt virt-manager qemu-kvm && \
    dnf clean all

# Configure firewall for local streaming and device discovery
RUN firewall-offline-cmd --add-service=kdeconnect || true && \
    firewall-offline-cmd --add-port=5353/udp --add-port=7000-7001/tcp --add-port=7011/udp --add-port=47984-48010/tcp --add-port=47984-48010/udp || true

# Prepare system services
RUN systemctl mask power-profiles-daemon.service cosmic-greeter.service && \
    systemctl enable \
        tlp.service \
        thermald.service \
        mbpfan.service \
        lactd.service \
        usbmuxd.service \
        waydroid-container.service \
        libvirtd.service \
        sddm.service
DOCKERFILE

# 2. Universal Hardware Power Profile
cat << 'TLPCONF' > system_files/etc/tlp.d/99-hardware-control.conf
CPU_SCALING_GOVERNOR_ON_AC=performance
CPU_SCALING_GOVERNOR_ON_BAT=powersave
CPU_MAX_PERF_ON_AC=90
CPU_MAX_PERF_ON_BAT=70
CPU_BOOST_ON_AC=1
CPU_BOOST_ON_BAT=0
RUNTIME_PM_ON_AC=auto
RUNTIME_PM_ON_BAT=auto
USB_AUTOSUSPEND=1
TLPCONF

# 3. User Services
cat << 'UXSERVICE' > system_files/etc/systemd/user/uxplay.service
[Unit]
Description=AirPlay Receiver
After=network.target graphical-session.target

[Service]
ExecStart=/usr/bin/uxplay -n "Atomic-Receiver" -vs waylandsink
Restart=on-failure

[Install]
WantedBy=default.target
UXSERVICE

# 4. Helper Utilities
cat << 'ANDROID_VD' > system_files/usr/local/bin/android-virtual-desktop
#!/usr/bin/env bash
exec scrcpy --new-display=1920x1080/180 --turn-screen-off --stay-awake --keyboard=uhid --mouse=uhid "$@"
ANDROID_VD

cat << 'ANDROID_FEDORA' > system_files/usr/local/bin/deploy-fedora-to-android
#!/usr/bin/env bash
set -euo pipefail
adb wait-for-device
cat << 'INNER' > /tmp/install-fedora-termux.sh
#!/data/data/com.termux/files/usr/bin/bash
pkg update -y && pkg install -y proot-distro pulseaudio
proot-distro install fedora
echo "Installation complete."
INNER
adb push /tmp/install-fedora-termux.sh /sdcard/Download/install-fedora-termux.sh
rm -f /tmp/install-fedora-termux.sh
echo "Script pushed to device."
ANDROID_FEDORA

chmod +x system_files/usr/local/bin/android-virtual-desktop \
         system_files/usr/local/bin/deploy-fedora-to-android

# 5. Automated Kickstart Configuration
cat << 'ISOCONFIG' > iso-config/config.toml
[customizations.installer.kickstart]
contents = """
text
network --bootproto=dhcp --device=link --activate
zerombr
clearpart --all --initlabel

part /boot/efi --fstype="efi" --size=512 --fsoptions="umask=0077,shortname=winnt"
part /boot --fstype="ext4" --size=1024
part btrfs.01 --fstype="btrfs" --size=1 --grow
btrfs none --label=fedora btrfs.01
btrfs / --subvol --name=root fedora
btrfs /var/home --subvol --name=home fedora

bootloader --append="rhgb quiet intel_pstate=active"
reboot --eject

%post --erroronfail
refind-install --yes || true
systemctl --global enable uxplay.service || true
%end
"""
ISOCONFIG

# 6. Multi-Target GitHub Actions Workflow
cat << 'WORKFLOW' > .github/workflows/build.yml
name: Build Universal Atomic Images

on:
  push:
    branches: [ main ]
  workflow_dispatch:

jobs:
  build-image:
    strategy:
      matrix:
        include:
          - target: macbook
            edition: kinoite
            container_tag: macbook-atomic
          - target: server
            edition: kinoite
            container_tag: server-atomic
    runs-on: ubuntu-latest
    permissions:
      contents: read
      packages: write
    steps:
      - uses: actions/checkout@v4

      - uses: docker/login-action@v3
        with:
          registry: ghcr.io
          username: ${{ github.actor }}
          password: ${{ secrets.GITHUB_TOKEN }}

      - uses: docker/build-push-action@v6
        with:
          context: .
          build-args: TARGET_EDITION=${{ matrix.edition }}
          push: true
          tags: ghcr.io/${{ github.repository_owner }}/${{ matrix.container_tag }}:latest

      - name: Free Disk Space
        run: sudo rm -rf /usr/share/dotnet /opt/ghc /usr/local/share/boost

      - name: Build Installer ISO
        run: |
          mkdir -p output
          sudo podman run --rm --privileged --pull=newer \
            --security-opt label=type:unconfined_t \
            -v $(pwd)/iso-config/config.toml:/config.toml:ro \
            -v $(pwd)/output:/output \
            -v /var/lib/containers/storage:/var/lib/containers/storage \
            quay.io/centos-bootc/bootc-image-builder:latest \
            --type anaconda-iso \
            --config /config.toml \
            ghcr.io/${{ github.repository_owner }}/${{ matrix.container_tag }}:latest

      - uses: actions/upload-artifact@v4
        with:
          name: atomic-installer-${{ matrix.target }}
          path: output/bootiso/install.iso
          retention-days: 14
WORKFLOW

chmod +x generate-deployment-repo.sh
echo "Deployment repository generator created. Execute script to build workspace."
