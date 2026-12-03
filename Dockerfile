ARG TARGET_EDITION=kinoite
FROM ghcr.io/ublue-os/${TARGET_EDITION}-main:latest

COPY system_files/ /

# Layer desktop environments, hardware controls, virtualization, and mobile integration
RUN dnf copr enable -y ryanabx/cosmic-epoch && \
    dnf copr enable -y ilyaz/LACT && \
    dnf copr enable -y zeno/scrcpy && \
    dnf install -y --setopt=install_weak_deps=False \
        cosmic-desktop \
        thermald lact \
        lm_sensors smartmontools nvme-cli msr-tools \
        rEFInd yad lm_sensors nvme-cli smartmontools kernel-tools tuned-gtk efibootmgr parted dmg2img \
        libimobiledevice ifuse usbmuxd uxplay gstreamer1-libav gstreamer1-plugins-bad-free \
        android-tools scrcpy waydroid \
        podman podman-compose distrobox \
        libvirt virt-manager qemu-kvm && \
    dnf clean all

# Configure firewall for local streaming and device discovery
RUN firewall-offline-cmd --add-service=kdeconnect || true && \
    firewall-offline-cmd --add-port=5353/udp --add-port=7000-7001/tcp --add-port=7011/udp --add-port=47984-48010/tcp --add-port=47984-48010/udp || true

# Prepare system services
RUN systemctl mask cosmic-greeter.service || true && \
    for svc in thermald.service lactd.service usbmuxd.service waydroid-container.service libvirtd.service sddm.service; do \
        systemctl enable -f "$svc" || echo "Skipping unavailable/static unit: $svc"; \
    done
