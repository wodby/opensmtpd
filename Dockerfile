# check=skip=InvalidDefaultArgInFrom

# The Makefile supplies the required digest-pinned BASE_IMAGE argument.

ARG BASE_IMAGE
FROM ${BASE_IMAGE}

ARG OPENSMTPD_VER

ENV OPENSMTPD_VER="${OPENSMTPD_VER}"

# Keep rebuilds on the package revision selected for both architectures.
COPY .opensmtpd-package /tmp/.opensmtpd-package

RUN set -eux; \
    package_version="$(cat /tmp/.opensmtpd-package)"; \
    upstream_version="${package_version%-r*}"; \
    upstream_version="${upstream_version%_p*}"; \
    test "${upstream_version}" = "${OPENSMTPD_VER}"; \
    \
    # Alpine busybox 1.37.0-r21 adds an unused klogd account with uid 100 and
    # gid 101, which shifted the IDs the opensmtpd package assigns to smtpd and
    # smtpq. Existing spool volumes are owned by the original IDs, so remove
    # klogd and create both accounts with those IDs before installing.
    if getent passwd klogd >/dev/null; then deluser klogd; fi; \
    if getent group klogd >/dev/null; then delgroup klogd; fi; \
    addgroup -g 101 -S smtpd; \
    adduser -u 100 -S -D -H -h /dev/null -s /sbin/nologin -G smtpd -g "SMTP Daemon" smtpd; \
    addgroup -g 102 -S smtpq; \
    adduser -u 101 -S -D -H -h /dev/null -s /sbin/nologin -G smtpq -g "SMTPD Queue" smtpq; \
    \
    apk add --no-cache -t opensmtpd-rundeps \
        libressl \
        make \
        "opensmtpd=${package_version}"; \
    \
    rm /tmp/.opensmtpd-package; \
    mkdir -p /var/spool/smtpd

ARG TARGETPLATFORM
ARG GOTPL_VERSION=0.6.13

# gotpl renders the configuration templates in /etc/gotpl when the container starts.
RUN set -ex; \
    set -o pipefail; \
    platform="${TARGETPLATFORM:-linux/amd64}"; \
    url="https://github.com/wodby/gotpl/releases/download/${GOTPL_VERSION}/gotpl-${platform/\//-}.tar.gz"; \
    wget -qO- "${url}" | tar xz --no-same-owner -C /usr/local/bin

VOLUME /var/spool/smtpd
WORKDIR /var/spool/smtpd

EXPOSE 25

COPY templates /etc/gotpl/
COPY docker-entrypoint.sh /
COPY bin/ /usr/local/bin/

ENTRYPOINT ["/docker-entrypoint.sh"]

CMD ["smtpd", "-dv"]
