FROM debian:13

RUN --mount=type=cache,id=debian13-apt-cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,id=debian13-apt-lists,target=/var/lib/apt/lists,sharing=locked \
    rm -f /etc/apt/apt.conf.d/docker-clean \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
        systemd-sysv \
        dbus \
        ca-certificates \
        curl \
        git \
        xz-utils \
        nix-setup-systemd

RUN printf '\n%s\n' \
    'experimental-features = nix-command flakes' \
    'sandbox = false' \
    'max-jobs = 1' \
    'cores = 2' \
    >>/etc/nix/nix.conf

CMD ["/sbin/init"]
